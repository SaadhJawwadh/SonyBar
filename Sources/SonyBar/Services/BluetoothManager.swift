import Foundation
import AppKit
import IOBluetooth
import IOKit
import Combine

/// Pure low-battery alert evaluator with charging suppression and +5% hysteresis.
public enum LowBatteryEvaluator {
    public static func evaluate(
        level: Int?,
        isAnyCharging: Bool,
        threshold: Int,
        alreadyNotified: Bool,
        enabled: Bool
    ) -> (shouldNotify: Bool, nextNotified: Bool) {
        guard enabled, let level else {
            return (false, alreadyNotified)
        }
        if isAnyCharging || level >= threshold + 5 {
            return (false, false)
        }
        if level <= threshold && !alreadyNotified {
            return (true, true)
        }
        return (false, alreadyNotified)
    }
}

/// Monitors macOS Bluetooth connections for Sony WH/WF/LinkBuds/ULT/CH headphones
/// and Google Pixel Buds (Pro 2, Pro, A-Series, 2a), managing Sony MDR v1/v2 and
/// Google Fast Pair Message Stream RFCOMM channels, sleep/wake lifecycle, retries,
/// diagnostics, low-battery alerts, and connection announcements.
@MainActor
public final class BluetoothManager: NSObject, ObservableObject {
    @Published public private(set) var devices: [SonyDevice] = []
    @Published public var selectedDeviceID: String?
    @Published public private(set) var statusMessage: String = "Scanning paired headphones…"
    @Published public private(set) var isBluetoothPoweredOn: Bool = true
    @Published public private(set) var isRefreshing: Bool = false

    let announcements: AnnouncementService
    let settings: AppSettings
    let diagnostics: DiagnosticsLogger?
    let monitoring = MonitoringStorage()

    var rxBuffers: [String: Data] = [:]
    var txSequence: [String: UInt8] = [:]
    var txQueues: [String: MDRTXQueue] = [:]
    var awaitingAck: [String: Bool] = [:]
    var consecutiveAckTimeouts: [String: Int] = [:]
    var ackReconnectAttempts: [String: Int] = [:]
    var ackTimeoutTasks: [String: Task<Void, Never>] = [:]

    var retryAttempts: [String: Int] = [:]
    var retryTasks: [String: Task<Void, Never>] = [:]
    var pendingAnnounceTasks: [String: Task<Void, Never>] = [:]
    var pendingModeTasks: [String: Task<Void, Never>] = [:]
    var ringResetTasks: [String: Task<Void, Never>] = [:]
    var pendingConnectPreference: Set<String> = []
    var announcedOnCurrentConnection: Set<String> = []
    var lastConnectEventAt: [String: Date] = [:]
    var wakeTask: Task<Void, Never>?
    var iokitTask: Task<Void, Never>?
    var refreshResetTask: Task<Void, Never>?
    var isSleeping: Bool = false

    static let pollIntervalSeconds: TimeInterval = 60.0
    static let retryDelaysSeconds: [Double] = [1.5, 3.0, 6.0]
    static let duplicateConnectDebounceSeconds: TimeInterval = 2.0
    static let ringAutoResetSeconds: UInt64 = 30
    static let maxRXBufferBytes = 16_384
    static let maxTXQueueCount = 32
    static let maxConsecutiveAckTimeouts = 5
    static let maxAckReconnectAttempts = 2
    static let maxPendingWriteBuffers = 64
    static let maxWriteBufferAge: TimeInterval = 30.0
    static let defaultSonyFallbackChannel: BluetoothRFCOMMChannelID = 9

    public var hasConnectedDevice: Bool {
        devices.contains(where: { $0.isConnected })
    }

    public var selectedDevice: SonyDevice? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) { return match }
        return devices.first(where: { $0.isConnected }) ?? devices.first
    }

    public init(
        settings: AppSettings,
        announcements: AnnouncementService,
        diagnostics: DiagnosticsLogger? = nil
    ) {
        self.settings = settings
        self.announcements = announcements
        self.diagnostics = diagnostics
        super.init()
        startMonitoring()
    }

    deinit {
        monitoring.tearDown()
    }

    // MARK: - Batched State Mutations

    func mutateDevice(at idx: Int, _ body: (inout SonyDevice) -> Void) {
        guard devices.indices.contains(idx) else { return }
        var updated = devices[idx]
        body(&updated)
        if updated != devices[idx] {
            devices[idx] = updated
        }
    }

    func mutateDevice(id: String, _ body: (inout SonyDevice) -> Void) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        mutateDevice(at: idx, body)
    }

    func resetTelemetry(on device: inout SonyDevice) {
        device.battery = BatteryState()
        device.batterySource = .none
        device.hasVolumeReading = false
        device.remainingBatteryMinutes = nil
        device.leftBudActive = nil
        device.rightBudActive = nil
        device.lowBatteryNotified = false
        device.isControlChannelReady = false
        device.controlChannelState = .disconnected
        device.lastControlError = nil
        device.isRinging = false
        device.lastUpdated = Date()
    }

    func isControlChannelInFlight(_ state: ControlChannelState) -> Bool {
        switch state {
        case .connecting, .retrying:
            return true
        case .disconnected, .ready, .failed:
            return false
        }
    }

    // MARK: - Lifecycle

    public func startMonitoring() {
        updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
        registerWorkspaceObserversIfNeeded()
        if !monitoring.hasConnectNotification {
            let note = IOBluetoothDevice.register(
                forConnectNotifications: self,
                selector: #selector(handleBluetoothConnect(_:device:))
            )
            monitoring.setConnectNotification(note)
        }
        startPollTimer()
        if isBluetoothPoweredOn {
            refreshPairedDevices(announceNewlyConnected: false)
        } else {
            statusMessage = "Bluetooth is turned off"
        }
    }

    public func stopMonitoring() {
        wakeTask?.cancel()
        wakeTask = nil
        iokitTask?.cancel()
        iokitTask = nil
        refreshResetTask?.cancel()
        refreshResetTask = nil
        cancelAllDeviceTasks()
        rxBuffers.removeAll()
        txQueues.removeAll()
        awaitingAck.removeAll()
        consecutiveAckTimeouts.removeAll()
        ackReconnectAttempts.removeAll()
        retryAttempts.removeAll()
        pendingConnectPreference.removeAll()
        lastConnectEventAt.removeAll()
        monitoring.tearDown()
        isRefreshing = false
        diagnostics?.log("Stopped Bluetooth monitoring", category: .bluetooth)
    }

    private func startPollTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollAllConnectedDevices()
            }
        }
        monitoring.setPollTimer(timer)
    }

    private func registerWorkspaceObserversIfNeeded() {
        guard !monitoring.hasWorkspaceObservers else { return }
        let center = NSWorkspace.shared.notificationCenter
        let sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWillSleep()
            }
        }
        let wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDidWake()
            }
        }
        monitoring.setWorkspaceObservers([sleepObserver, wakeObserver])
    }

    private func handleWillSleep() {
        isSleeping = true
        wakeTask?.cancel()
        wakeTask = nil
        iokitTask?.cancel()
        iokitTask = nil
        monitoring.setPollTimer(nil)
        cancelAllDeviceTasks()

        let addresses = Set(monitoring.allActiveAddresses())
            .union(rxBuffers.keys)
            .union(txQueues.keys)
            .union(devices.map(\.id))
        for address in addresses {
            clearChannelState(for: address)
        }

        var updatedDevices = devices
        for idx in updatedDevices.indices {
            updatedDevices[idx].isControlChannelReady = false
            updatedDevices[idx].controlChannelState = .disconnected
            updatedDevices[idx].isRinging = false
        }
        if updatedDevices != devices {
            devices = updatedDevices
        }

        retryAttempts.removeAll()
        diagnostics?.log("System sleeping — paused Bluetooth channels and polling", category: .bluetooth)
    }

    private func handleDidWake() {
        isSleeping = false
        wakeTask?.cancel()
        diagnostics?.log("System woke — resuming Bluetooth monitoring in 1.5s", category: .bluetooth)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self, !self.isSleeping else { return }
            self.startPollTimer()
            self.updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
            if self.isBluetoothPoweredOn {
                self.refreshPairedDevices(announceNewlyConnected: false)
            } else {
                self.statusMessage = "Bluetooth is turned off"
            }
        }
    }

    func cancelAllDeviceTasks() {
        for task in ackTimeoutTasks.values { task.cancel() }
        ackTimeoutTasks.removeAll()
        for task in retryTasks.values { task.cancel() }
        retryTasks.removeAll()
        for task in pendingAnnounceTasks.values { task.cancel() }
        pendingAnnounceTasks.removeAll()
        for task in pendingModeTasks.values { task.cancel() }
        pendingModeTasks.removeAll()
        for task in ringResetTasks.values { task.cancel() }
        ringResetTasks.removeAll()
    }

    func updateBluetoothPowerState(triggerRefreshOnPowerUp: Bool) {
        let poweredOn = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        let previous = isBluetoothPoweredOn
        if previous != poweredOn {
            isBluetoothPoweredOn = poweredOn
            diagnostics?.log(
                poweredOn ? "Bluetooth radio powered ON" : "Bluetooth radio powered OFF",
                category: .bluetooth,
                level: poweredOn ? .info : .warning
            )
            if !poweredOn {
                statusMessage = "Bluetooth is turned off"
                cancelAllDeviceTasks()
                for address in monitoring.allActiveAddresses() {
                    clearChannelState(for: address)
                }
                var updatedDevices = devices
                for idx in updatedDevices.indices where updatedDevices[idx].isConnected {
                    updatedDevices[idx].isConnected = false
                    resetTelemetry(on: &updatedDevices[idx])
                }
                if updatedDevices != devices {
                    devices = updatedDevices
                }
            } else if triggerRefreshOnPowerUp {
                refreshPairedDevices(announceNewlyConnected: false)
            }
        } else if !poweredOn {
            isBluetoothPoweredOn = false
        }
    }

    // MARK: - Device Discovery & Connect/Disconnect

    public func refreshPairedDevices(announceNewlyConnected: Bool = false) {
        isRefreshing = true
        refreshResetTask?.cancel()
        refreshResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }
            self.isRefreshing = false
        }

        updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
        guard isBluetoothPoweredOn else {
            statusMessage = "Bluetooth is turned off"
            return
        }

        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            statusMessage = "No paired Bluetooth devices found."
            return
        }

        var discovered: [SonyDevice] = []
        var pendingAttachments: [(IOBluetoothDevice, Bool, Bool)] = []

        for btDevice in paired {
            let name = btDevice.name ?? ""
            guard let address = btDevice.addressString else { continue }
            let classification = classifyDevice(btDevice)
            guard classification.supported else { continue }

            let isConnected = btDevice.isConnected()
            if var existing = devices.first(where: { $0.id == address }) {
                let wasConnected = existing.isConnected
                existing.isConnected = isConnected
                existing.name = name
                existing.formFactor = classification.formFactor

                if classification.preferredProtocol == .fastPair {
                    existing.protocolVersion = .fastPair
                    existing.modelFamily = .pixelBuds
                } else if existing.modelFamily == .wh1000xm6 {
                    existing.protocolVersion = classification.preferredProtocol
                } else if existing.protocolVersion == .v1 {
                    existing.modelFamily = .v1Legacy
                } else {
                    existing.protocolVersion = classification.preferredProtocol
                    existing.modelFamily = classification.modelFamily
                }

                if wasConnected && !isConnected {
                    clearDeviceConnectionState(for: address)
                    resetTelemetry(on: &existing)
                }

                discovered.append(existing)

                if isConnected && !wasConnected {
                    pendingAttachments.append((btDevice, announceNewlyConnected, true))
                } else if isConnected && wasConnected {
                    let channelOpen = monitoring.activeChannel(for: address)?.isOpen() == true
                    let inFlight = isControlChannelInFlight(existing.controlChannelState)
                    if !existing.isControlChannelReady && !channelOpen && !inFlight {
                        pendingAttachments.append((btDevice, false, false))
                    }
                }
            } else {
                let model = SonyDevice(
                    id: address,
                    name: name,
                    formFactor: classification.formFactor,
                    protocolVersion: classification.preferredProtocol,
                    modelFamily: classification.modelFamily,
                    isConnected: isConnected
                )
                discovered.append(model)
                if isConnected {
                    pendingAttachments.append((btDevice, announceNewlyConnected, true))
                }
            }
        }

        let sorted = discovered.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name < $1.name
        }
        if sorted != devices {
            devices = sorted
        }

        for (btDevice, shouldAnnounce, isFreshConnect) in pendingAttachments {
            attachToConnectedDevice(btDevice, announce: shouldAnnounce, isFreshConnect: isFreshConnect)
        }

        syncIOKitBatteryFallback()

        if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
            selectedDeviceID = devices.first(where: { $0.isConnected })?.id ?? devices.first?.id
        }

        if devices.isEmpty {
            statusMessage = "Pair Sony WH/WF/LinkBuds or Pixel Buds in Bluetooth Settings"
        } else if let active = selectedDevice, active.isConnected {
            statusMessage = active.isControlChannelReady ? "\(active.name) ready" : "\(active.name) connected"
        } else {
            statusMessage = "Waiting for headphones to connect"
        }
    }

    /// Classifies paired Bluetooth devices by name first, then falls back to cached SDP service UUIDs
    /// so user-renamed headphones continue to work.
    func classifyDevice(_ btDevice: IOBluetoothDevice) -> (
        supported: Bool,
        formFactor: SonyDeviceFormFactor,
        preferredProtocol: MDRProtocolVersion,
        modelFamily: SonyModelFamily
    ) {
        let name = btDevice.name ?? ""
        let byName = SonyDevice.classify(deviceName: name)
        if byName.supported {
            return byName
        }

        if let v2UUID = makeSDPUUID(from: MDRFrameCodec.serviceUUIDv2),
           btDevice.getServiceRecord(for: v2UUID) != nil {
            let formFactor = inferFormFactor(for: btDevice, defaultValue: .overEar)
            return (true, formFactor, .v2, .v2Standard)
        }

        if let v1UUID = makeSDPUUID(from: MDRFrameCodec.serviceUUIDv1),
           btDevice.getServiceRecord(for: v1UUID) != nil {
            let formFactor = inferFormFactor(for: btDevice, defaultValue: .overEar)
            return (true, formFactor, .v1, .v1Legacy)
        }

        if let fastPairUUID = makeSDPUUID(from: FastPairProtocol.serviceUUID),
           btDevice.getServiceRecord(for: fastPairUUID) != nil {
            return (true, .earbuds, .fastPair, .pixelBuds)
        }

        return (false, .overEar, .v2, .v2Standard)
    }

    private func inferFormFactor(
        for btDevice: IOBluetoothDevice,
        defaultValue: SonyDeviceFormFactor
    ) -> SonyDeviceFormFactor {
        let lower = (btDevice.name ?? "").lowercased()
        if lower.contains("bud") || lower.contains("wf-") || lower.contains("inzone") || lower.contains("ear") {
            return .earbuds
        }
        if lower.contains("wh-") || lower.contains("headphone") || lower.contains("over") || lower.contains("mdr") {
            return .overEar
        }
        // Bluetooth Major Device Class 0x04 = Audio/Video, Minor 0x06 = Headphones.
        if btDevice.deviceClassMajor == BluetoothDeviceClassMajor(0x04) {
            if btDevice.deviceClassMinor == BluetoothDeviceClassMinor(0x06) {
                return .overEar
            }
        }
        return defaultValue
    }

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
        let name = device.name ?? ""
        guard let address = device.addressString else { return }
        let classification = classifyDevice(device)
        guard classification.supported else { return }

        // Guard re-entrant profile/ACL connect notifications on an already-connected device
        // so active RFCOMM channels and retry loops are never torn down repeatedly.
        if let idx = devices.firstIndex(where: { $0.id == address }), devices[idx].isConnected {
            mutateDevice(at: idx) { existing in
                existing.name = name
                existing.formFactor = classification.formFactor
                if classification.preferredProtocol == .fastPair {
                    existing.protocolVersion = .fastPair
                    existing.modelFamily = .pixelBuds
                } else if existing.modelFamily == .wh1000xm6 {
                    existing.protocolVersion = classification.preferredProtocol
                } else if existing.protocolVersion != .v1 {
                    existing.protocolVersion = classification.preferredProtocol
                    existing.modelFamily = classification.modelFamily
                }
            }

            let current = devices[idx]
            let channelOpen = monitoring.activeChannel(for: address)?.isOpen() == true
            if channelOpen
                || current.controlChannelState == .ready
                || isControlChannelInFlight(current.controlChannelState) {
                return
            }

            let now = Date()
            if let last = lastConnectEventAt[address],
               now.timeIntervalSince(last) < Self.duplicateConnectDebounceSeconds {
                return
            }
            lastConnectEventAt[address] = now
            openControlChannel(for: device, address: address, isRetry: false)
            return
        }

        lastConnectEventAt[address] = Date()
        announcedOnCurrentConnection.remove(address)
        clearDeviceConnectionState(for: address)

        if let idx = devices.firstIndex(where: { $0.id == address }) {
            mutateDevice(at: idx) { existing in
                existing.isConnected = true
                existing.name = name
                existing.formFactor = classification.formFactor
                existing.modelFamily = classification.modelFamily
                existing.protocolVersion = classification.preferredProtocol
                resetTelemetry(on: &existing)
            }
        } else {
            let newDevice = SonyDevice(
                id: address,
                name: name,
                formFactor: classification.formFactor,
                protocolVersion: classification.preferredProtocol,
                modelFamily: classification.modelFamily,
                isConnected: true
            )
            devices.insert(newDevice, at: 0)
        }

        selectedDeviceID = address
        statusMessage = "\(name) connected"
        diagnostics?.log("Device connected: \(name) (\(classification.preferredProtocol.rawValue))", category: .bluetooth)
        attachToConnectedDevice(device, announce: true, isFreshConnect: true)
    }

    @objc private func handleBluetoothDisconnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        let name = device.name ?? "Headphones"

        clearDeviceConnectionState(for: address)
        announcedOnCurrentConnection.remove(address)
        lastConnectEventAt.removeValue(forKey: address)
        monitoring.setDisconnectNotification(nil, for: address)

        if let idx = devices.firstIndex(where: { $0.id == address }) {
            mutateDevice(at: idx) { existing in
                existing.isConnected = false
                resetTelemetry(on: &existing)
            }
        }
        if selectedDeviceID == address {
            selectedDeviceID = devices.first(where: { $0.isConnected })?.id ?? devices.first?.id
        }
        statusMessage = "\(name) disconnected"
        diagnostics?.log("Device disconnected: \(name)", category: .bluetooth)
        announcements.announceDisconnected(deviceName: name)
    }

    func clearDeviceConnectionState(for address: String) {
        pendingAnnounceTasks[address]?.cancel()
        pendingAnnounceTasks.removeValue(forKey: address)
        pendingModeTasks[address]?.cancel()
        pendingModeTasks.removeValue(forKey: address)
        ringResetTasks[address]?.cancel()
        ringResetTasks.removeValue(forKey: address)
        pendingConnectPreference.remove(address)
        retryTasks[address]?.cancel()
        retryTasks.removeValue(forKey: address)
        retryAttempts.removeValue(forKey: address)
        ackReconnectAttempts.removeValue(forKey: address)
        clearChannelState(for: address)
    }

    func clearChannelState(for address: String) {
        ackTimeoutTasks[address]?.cancel()
        ackTimeoutTasks.removeValue(forKey: address)
        txQueues.removeValue(forKey: address)
        awaitingAck[address] = false
        consecutiveAckTimeouts[address] = 0
        monitoring.setActiveChannel(nil, for: address)
        rxBuffers.removeValue(forKey: address)
        monitoring.sweepStaleWriteBuffers(
            for: address,
            maxPending: Self.maxPendingWriteBuffers,
            maxAge: Self.maxWriteBufferAge
        )
    }

    func setControlState(_ state: ControlChannelState, error: String? = nil, for address: String) {
        mutateDevice(id: address) { device in
            device.controlChannelState = state
            device.lastControlError = error
            device.isControlChannelReady = (state == .ready)
        }
    }

    func setStatusMessage(_ message: String) {
        if statusMessage != message {
            statusMessage = message
        }
    }

    func attachToConnectedDevice(_ btDevice: IOBluetoothDevice, announce: Bool, isFreshConnect: Bool) {
        guard let address = btDevice.addressString else { return }
        if isFreshConnect {
            pendingConnectPreference.insert(address)
        }
        let disconnectNote = btDevice.register(
            forDisconnectNotification: self,
            selector: #selector(handleBluetoothDisconnect(_:device:))
        )
        monitoring.setDisconnectNotification(disconnectNote, for: address)
        openControlChannel(for: btDevice, address: address, isRetry: false)

        if announce {
            pendingAnnounceTasks[address]?.cancel()
            pendingAnnounceTasks[address] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.fireConnectAnnouncementIfNeeded(for: address)
            }
        }
    }

    func fireConnectAnnouncementIfNeeded(for address: String) {
        guard !announcedOnCurrentConnection.contains(address),
              let device = devices.first(where: { $0.id == address && $0.isConnected }) else { return }
        announcedOnCurrentConnection.insert(address)
        pendingAnnounceTasks[address]?.cancel()
        pendingAnnounceTasks.removeValue(forKey: address)
        announcements.announceConnected(device: device)
    }

    // MARK: - Public Controls

    public func reconnectControlChannel(for deviceID: String) {
        ackReconnectAttempts.removeValue(forKey: deviceID)
        performAutomaticControlReconnect(for: deviceID, logPrefix: "Manual control channel reconnect requested")
    }

    public func connect(deviceID: String) {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID) else { return }
        if btDevice.isConnected() {
            attachToConnectedDevice(btDevice, announce: false, isFreshConnect: false)
            return
        }
        statusMessage = "Connecting…"
        diagnostics?.log("Opening Bluetooth connection to \(deviceID)", category: .bluetooth)
        let status = btDevice.openConnection(self)
        if status != kIOReturnSuccess {
            let message = "Failed to start connection (status \(status))"
            statusMessage = message
            diagnostics?.log(message, category: .bluetooth, level: .warning)
        }
    }

    @objc nonisolated public func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard status != kIOReturnSuccess else { return }
        let name = device?.name ?? device?.addressString ?? "device"
        Task { @MainActor [weak self] in
            guard let self else { return }
            let message = "Could not connect to \(name) (status \(status))"
            self.statusMessage = message
            self.diagnostics?.log(message, category: .bluetooth, level: .warning)
        }
    }

    public func disconnect(deviceID: String) {
        clearDeviceConnectionState(for: deviceID)
        statusMessage = "Disconnecting…"
        diagnostics?.log("Closing Bluetooth connection to \(deviceID)", category: .bluetooth)
        Task.detached(priority: .userInitiated) {
            _ = IOBluetoothDevice(addressString: deviceID)?.closeConnection()
        }
    }

    public func announceCurrentStatus(for deviceID: String) {
        guard let device = devices.first(where: { $0.id == deviceID }) else { return }
        if device.isConnected {
            announcements.announceConnected(device: device)
        } else {
            announcements.announceDisconnected(deviceName: device.name)
        }
    }

    public func cycleNoiseControl(for deviceID: String) {
        guard let device = devices.first(where: { $0.id == deviceID }),
              device.isConnected,
              device.capabilities.supportsNoiseControl else { return }
        let nextMode: NoiseControlMode
        switch device.noiseControlMode {
        case .noiseCanceling:
            nextMode = .ambientSound
        case .ambientSound:
            nextMode = .off
        case .off:
            nextMode = .noiseCanceling
        }
        setNoiseControl(mode: nextMode, for: deviceID)
        diagnostics?.log(
            "Cycled noise control for \(device.name) to \(nextMode.label(for: device.modelFamily))",
            category: .protocolLayer
        )
    }

    public func setNoiseControl(mode: NoiseControlMode, ambientLevel: Int? = nil, focusOnVoice: Bool? = nil, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        let level = ambientLevel ?? devices[idx].ambientLevel
        let voice = focusOnVoice ?? devices[idx].focusOnVoice
        let isPixel = devices[idx].isPixelBuds
        let modelFamily = devices[idx].modelFamily
        let fpVersion = devices[idx].fastPairANCVersion
        let fpUIToggles = devices[idx].fastPairUIToggles
        let fpSettable = devices[idx].fastPairSettableToggles

        mutateDevice(at: idx) { device in
            device.noiseControlMode = mode
            device.ambientLevel = level
            device.focusOnVoice = voice
        }

        if isPixel {
            let packet = FastPairProtocol.setANCState(
                mode: mode,
                version: fpVersion,
                uiToggles: fpUIToggles,
                settableToggles: fpSettable
            )
            writeRawData(packet, to: deviceID)
        } else {
            enqueueSonyPayload(
                MDRCommands.setNCASM(
                    mode: mode,
                    ambientLevel: level,
                    focusOnVoice: voice,
                    modelFamily: modelFamily
                ),
                to: deviceID
            )
        }
    }

    public func ringPixelBuds(mask: UInt8, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), devices[idx].isPixelBuds else { return }
        ringResetTasks[deviceID]?.cancel()
        ringResetTasks.removeValue(forKey: deviceID)

        let isRinging = (mask != 0x00)
        mutateDevice(at: idx) { device in
            device.isRinging = isRinging
        }
        writeRawData(FastPairProtocol.ringDevice(mask: mask), to: deviceID)

        if isRinging {
            ringResetTasks[deviceID] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.ringAutoResetSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.ringResetTasks.removeValue(forKey: deviceID)
                self.mutateDevice(id: deviceID) { device in
                    device.isRinging = false
                }
            }
        }
    }

    public func setVolume(_ level: Int, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        let clamped = max(0, min(30, level))
        mutateDevice(at: idx) { device in
            device.volume = clamped
            device.hasVolumeReading = true
        }
        enqueueSonyPayload(MDRCommands.setVolume(clamped), to: deviceID)
    }

    public func setEQPreset(_ preset: EQPreset, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        mutateDevice(at: idx) { device in
            device.eqPreset = preset
        }
        enqueueSonyPayload(MDRCommands.setEQ(preset: preset), to: deviceID)
    }

    public func setSpeakToChat(_ enabled: Bool, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        let modelFamily = devices[idx].modelFamily
        let sensitivity = devices[idx].speakToChatSensitivity
        let timeout = devices[idx].speakToChatTimeout
        mutateDevice(at: idx) { device in
            device.speakToChatEnabled = enabled
        }
        let payload = MDRCommands.setSpeakToChat(
            enabled: enabled,
            modelFamily: modelFamily,
            sensitivity: sensitivity,
            timeout: timeout
        )
        enqueueSonyPayload(payload, to: deviceID)
    }

    public func setDSEEExtreme(_ enabled: Bool, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        mutateDevice(at: idx) { device in
            device.dseeExtremeEnabled = enabled
        }
        enqueueSonyPayload(MDRCommands.setDSEE(enabled: enabled), to: deviceID)
    }

    // MARK: - Polling & Battery Helpers

    public func pollAllConnectedDevices() {
        guard !isSleeping else { return }
        updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
        guard isBluetoothPoweredOn else { return }

        syncIOKitBatteryFallback()
        for device in devices where device.isConnected {
            if monitoring.activeChannel(for: device.id)?.isOpen() == true {
                enqueueStatePoll(for: device.id)
            } else if !isControlChannelInFlight(device.controlChannelState),
                      let btDevice = IOBluetoothDevice(addressString: device.id) {
                openControlChannel(for: btDevice, address: device.id, isRetry: false)
            }
        }
    }

    func syncIOKitBatteryFallback() {
        let targets: [(id: String, name: String)] = devices
            .filter { $0.isConnected && $0.batterySource != .rfcomm }
            .map { (id: $0.id, name: $0.name) }
        guard !targets.isEmpty else { return }

        iokitTask?.cancel()
        iokitTask = Task { [weak self] in
            let snapshots = await Task.detached(priority: .utility) {
                IOKitBatteryReader.readAllBatteries(for: targets)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.applyIOKitSnapshots(snapshots)
        }
    }

    private func applyIOKitSnapshots(_ snapshots: [String: IOKitBatteryReader.Snapshot]) {
        var updatedDevices = devices
        var changedIDs: [String] = []

        for (id, snap) in snapshots {
            guard let idx = updatedDevices.firstIndex(where: { $0.id == id && $0.isConnected }),
                  updatedDevices[idx].batterySource != .rfcomm else {
                continue
            }

            var updated = false
            if updatedDevices[idx].formFactor == .earbuds {
                if let l = snap.left { updatedDevices[idx].battery.leftLevel = l; updated = true }
                if let r = snap.right { updatedDevices[idx].battery.rightLevel = r; updated = true }
                if let c = snap.cradle { updatedDevices[idx].battery.caseLevel = c; updated = true }
                if updatedDevices[idx].battery.leftLevel == nil && updatedDevices[idx].battery.rightLevel == nil,
                   let combined = snap.single {
                    updatedDevices[idx].battery.singleLevel = combined
                    updated = true
                }
            } else if let s = snap.single {
                updatedDevices[idx].battery.singleLevel = s
                updated = true
            }

            if updated {
                updatedDevices[idx].batterySource = .iokit
                updatedDevices[idx].lastUpdated = Date()
                changedIDs.append(id)
            }
        }

        if updatedDevices != devices {
            devices = updatedDevices
        }

        for id in changedIDs {
            evaluateLowBattery(forID: id)
        }
    }

    func evaluateLowBattery(forID id: String) {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else { return }
        let device = devices[idx]
        guard device.isConnected else { return }

        let result = LowBatteryEvaluator.evaluate(
            level: device.battery.lowestActiveLevel,
            isAnyCharging: device.battery.isAnyCharging,
            threshold: settings.lowBatteryThreshold,
            alreadyNotified: device.lowBatteryNotified,
            enabled: settings.lowBatteryAlertEnabled
        )

        if result.nextNotified != device.lowBatteryNotified {
            mutateDevice(at: idx) { $0.lowBatteryNotified = result.nextNotified }
        }

        if result.shouldNotify, let level = device.battery.lowestActiveLevel {
            diagnostics?.log(
                "Low battery alert triggered for \(device.name) at \(level)% (threshold \(settings.lowBatteryThreshold)%)",
                category: .bluetooth,
                level: .warning
            )
            announcements.announceLowBattery(device: devices[idx], level: level)
        }
    }
}
