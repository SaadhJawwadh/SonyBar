import Foundation
import AppKit
import IOBluetooth
import IOKit
import Combine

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

    private let announcements: AnnouncementService
    private let settings: AppSettings
    private let diagnostics: DiagnosticsLogger?
    private let monitoring = MonitoringStorage()

    private var rxBuffers: [String: Data] = [:]
    private var txSequence: [String: UInt8] = [:]
    private var txQueues: [String: [(MDRDataType, [UInt8])]] = [:]
    private var awaitingAck: [String: Bool] = [:]
    private var consecutiveAckTimeouts: [String: Int] = [:]
    private var ackReconnectAttempts: [String: Int] = [:]
    private var ackTimeoutTasks: [String: Task<Void, Never>] = [:]

    private var retryAttempts: [String: Int] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var pendingAnnounceTasks: [String: Task<Void, Never>] = [:]
    private var pendingModeTasks: [String: Task<Void, Never>] = [:]
    private var pendingConnectPreference: Set<String> = []
    private var announcedOnCurrentConnection: Set<String> = []
    private var wakeTask: Task<Void, Never>?
    private var iokitTask: Task<Void, Never>?
    private var refreshResetTask: Task<Void, Never>?
    private var isSleeping: Bool = false

    private static let pollIntervalSeconds: TimeInterval = 60.0
    private static let retryDelaysSeconds: [Double] = [1.5, 3.0, 6.0]
    private static let maxRXBufferBytes = 16_384
    private static let maxTXQueueCount = 32
    private static let maxConsecutiveAckTimeouts = 5
    private static let maxAckReconnectAttempts = 2
    private static let maxPendingWriteBuffers = 64
    private static let maxWriteBufferAge: TimeInterval = 30.0
    private static let defaultSonyFallbackChannel: BluetoothRFCOMMChannelID = 9

    /// Heap-allocated buffer kept alive until `rfcommChannelWriteComplete` fires so
    /// `writeAsync` always reads pinned memory.
    private final class WriteBufferBox: @unchecked Sendable {
        let address: String
        let pointer: UnsafeMutableRawPointer
        let byteCount: Int
        let createdAt: Date

        init(data: Data, address: String) {
            self.address = address
            self.byteCount = data.count
            self.createdAt = Date()
            let alloc = UnsafeMutableRawPointer.allocate(
                byteCount: max(1, data.count),
                alignment: max(1, MemoryLayout<UInt8>.alignment)
            )
            if !data.isEmpty {
                data.withUnsafeBytes { rawBuffer in
                    if let source = rawBuffer.baseAddress {
                        alloc.copyMemory(from: source, byteCount: data.count)
                    }
                }
            }
            self.pointer = alloc
        }

        deinit {
            pointer.deallocate()
        }
    }

    /// Thread-safe holder for IOBluetooth notifications, RFCOMM channels, workspace observers,
    /// timer, and pinned write buffers so `deinit` (nonisolated) can tear down cleanly under
    /// both Swift 5.9 and Swift 6.
    private final class MonitoringStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var connectNotification: IOBluetoothUserNotification?
        private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
        private var workspaceObservers: [NSObjectProtocol] = []
        private var activeChannels: [String: IOBluetoothRFCOMMChannel] = [:]
        private var pollTimer: Timer?
        private var writeBuffers: [UInt: WriteBufferBox] = [:]
        private var nextWriteToken: UInt = 1

        var hasConnectNotification: Bool {
            lock.lock()
            defer { lock.unlock() }
            return connectNotification != nil
        }

        var hasWorkspaceObservers: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !workspaceObservers.isEmpty
        }

        func setConnectNotification(_ notification: IOBluetoothUserNotification?) {
            lock.lock()
            let old = connectNotification
            connectNotification = notification
            lock.unlock()
            old?.unregister()
        }

        func setDisconnectNotification(_ notification: IOBluetoothUserNotification?, for address: String) {
            lock.lock()
            let old = disconnectNotifications.removeValue(forKey: address)
            if let notification {
                disconnectNotifications[address] = notification
            }
            lock.unlock()
            old?.unregister()
        }

        func setWorkspaceObservers(_ observers: [NSObjectProtocol]) {
            lock.lock()
            let old = workspaceObservers
            workspaceObservers = observers
            lock.unlock()
            let center = NSWorkspace.shared.notificationCenter
            for observer in old {
                center.removeObserver(observer)
            }
        }

        func setPollTimer(_ timer: Timer?) {
            lock.lock()
            let old = pollTimer
            pollTimer = timer
            lock.unlock()
            old?.invalidate()
        }

        func activeChannel(for address: String) -> IOBluetoothRFCOMMChannel? {
            lock.lock()
            defer { lock.unlock() }
            return activeChannels[address]
        }

        func setActiveChannel(_ channel: IOBluetoothRFCOMMChannel?, for address: String) {
            lock.lock()
            let old = activeChannels.removeValue(forKey: address)
            if let channel {
                activeChannels[address] = channel
            }
            lock.unlock()
            if let old, old !== channel, old.isOpen() {
                old.close()
            }
        }

        func allActiveAddresses() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return Array(activeChannels.keys)
        }

        func storeWriteBuffer(_ box: WriteBufferBox) -> UInt {
            lock.lock()
            defer { lock.unlock() }
            var token = nextWriteToken
            if token == 0 { token = 1 }
            while writeBuffers[token] != nil {
                token &+= 1
                if token == 0 { token = 1 }
            }
            nextWriteToken = token &+ 1
            if nextWriteToken == 0 { nextWriteToken = 1 }
            writeBuffers[token] = box
            return token
        }

        func takeWriteBuffer(for token: UInt) -> WriteBufferBox? {
            lock.lock()
            defer { lock.unlock() }
            return writeBuffers.removeValue(forKey: token)
        }

        func sweepStaleWriteBuffers(for address: String?, maxPending: Int, maxAge: TimeInterval) {
            lock.lock()
            let now = Date()
            var keysToRemove: [UInt] = []
            var candidates: [(UInt, Date)] = []

            for (key, box) in writeBuffers {
                if let address, box.address != address { continue }
                if now.timeIntervalSince(box.createdAt) >= maxAge {
                    keysToRemove.append(key)
                } else {
                    candidates.append((key, box.createdAt))
                }
            }

            if candidates.count > maxPending {
                let overflow = candidates
                    .sorted { $0.1 < $1.1 }
                    .prefix(candidates.count - maxPending)
                keysToRemove.append(contentsOf: overflow.map(\.0))
            }

            var removed: [WriteBufferBox] = []
            for key in keysToRemove {
                if let box = writeBuffers.removeValue(forKey: key) {
                    removed.append(box)
                }
            }
            lock.unlock()
            _ = removed
        }

        private static let defaultMaxPendingWriteBuffers = 64
        private static let defaultMaxWriteBufferAge: TimeInterval = 30.0

        func tearDown() {
            lock.lock()
            let timer = pollTimer
            pollTimer = nil
            let connect = connectNotification
            connectNotification = nil
            let disconnects = Array(disconnectNotifications.values)
            disconnectNotifications.removeAll()
            let observers = workspaceObservers
            workspaceObservers.removeAll()
            let channels = Array(activeChannels.values)
            activeChannels.removeAll()
            lock.unlock()

            timer?.invalidate()
            connect?.unregister()
            for note in disconnects {
                note.unregister()
            }
            let center = NSWorkspace.shared.notificationCenter
            for observer in observers {
                center.removeObserver(observer)
            }
            for channel in channels where channel.isOpen() {
                channel.close()
            }
            sweepStaleWriteBuffers(
                for: nil,
                maxPending: Self.defaultMaxPendingWriteBuffers,
                maxAge: Self.defaultMaxWriteBufferAge
            )
        }
    }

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
        for idx in devices.indices {
            devices[idx].isControlChannelReady = false
            devices[idx].controlChannelState = .disconnected
            devices[idx].isRinging = false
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

    private func cancelAllDeviceTasks() {
        for task in ackTimeoutTasks.values { task.cancel() }
        ackTimeoutTasks.removeAll()
        for task in retryTasks.values { task.cancel() }
        retryTasks.removeAll()
        for task in pendingAnnounceTasks.values { task.cancel() }
        pendingAnnounceTasks.removeAll()
        for task in pendingModeTasks.values { task.cancel() }
        pendingModeTasks.removeAll()
    }

    private func updateBluetoothPowerState(triggerRefreshOnPowerUp: Bool) {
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
                for idx in devices.indices where devices[idx].isConnected {
                    devices[idx].isConnected = false
                    resetDeviceTelemetry(at: idx)
                }
            } else if triggerRefreshOnPowerUp {
                refreshPairedDevices(announceNewlyConnected: false)
            }
        } else if !poweredOn {
            isBluetoothPoweredOn = false
        }
    }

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
                existing.modelFamily = classification.modelFamily
                if existing.protocolVersion != .v1 || classification.preferredProtocol == .fastPair {
                    existing.protocolVersion = classification.preferredProtocol
                }
                if wasConnected && !isConnected {
                    clearDeviceConnectionState(for: address)
                    existing.battery = BatteryState()
                    existing.batterySource = .none
                    existing.hasVolumeReading = false
                    existing.remainingBatteryMinutes = nil
                    existing.leftBudActive = nil
                    existing.rightBudActive = nil
                    existing.lowBatteryNotified = false
                    existing.isControlChannelReady = false
                    existing.controlChannelState = .disconnected
                    existing.lastControlError = nil
                    existing.isRinging = false
                    existing.lastUpdated = Date()
                }
                discovered.append(existing)
                if isConnected && (!wasConnected || !existing.isControlChannelReady) {
                    pendingAttachments.append((btDevice, announceNewlyConnected && !wasConnected, !wasConnected))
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

        devices = discovered.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name < $1.name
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
    private func classifyDevice(_ btDevice: IOBluetoothDevice) -> (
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
        if btDevice.getDeviceClassMajor() == BluetoothDeviceClassMajor(0x04) {
            if btDevice.getDeviceClassMinor() == BluetoothDeviceClassMinor(0x06) {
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

        announcedOnCurrentConnection.remove(address)
        clearDeviceConnectionState(for: address)

        if let idx = devices.firstIndex(where: { $0.id == address }) {
            devices[idx].isConnected = true
            devices[idx].name = name
            devices[idx].formFactor = classification.formFactor
            devices[idx].modelFamily = classification.modelFamily
            devices[idx].protocolVersion = classification.preferredProtocol
            resetDeviceTelemetry(at: idx)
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
        monitoring.setDisconnectNotification(nil, for: address)

        if let idx = devices.firstIndex(where: { $0.id == address }) {
            devices[idx].isConnected = false
            resetDeviceTelemetry(at: idx)
        }
        if selectedDeviceID == address {
            selectedDeviceID = devices.first(where: { $0.isConnected })?.id ?? devices.first?.id
        }
        statusMessage = "\(name) disconnected"
        diagnostics?.log("Device disconnected: \(name)", category: .bluetooth)
        announcements.announceDisconnected(deviceName: name)
    }

    private func resetDeviceTelemetry(at idx: Int) {
        devices[idx].battery = BatteryState()
        devices[idx].batterySource = .none
        devices[idx].hasVolumeReading = false
        devices[idx].remainingBatteryMinutes = nil
        devices[idx].leftBudActive = nil
        devices[idx].rightBudActive = nil
        devices[idx].lowBatteryNotified = false
        devices[idx].isControlChannelReady = false
        devices[idx].controlChannelState = .disconnected
        devices[idx].lastControlError = nil
        devices[idx].isRinging = false
        devices[idx].lastUpdated = Date()
    }

    private func clearDeviceConnectionState(for address: String) {
        pendingAnnounceTasks[address]?.cancel()
        pendingAnnounceTasks.removeValue(forKey: address)
        pendingModeTasks[address]?.cancel()
        pendingModeTasks.removeValue(forKey: address)
        pendingConnectPreference.remove(address)
        retryTasks[address]?.cancel()
        retryTasks.removeValue(forKey: address)
        retryAttempts.removeValue(forKey: address)
        ackReconnectAttempts.removeValue(forKey: address)
        clearChannelState(for: address)
    }

    private func clearChannelState(for address: String) {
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

    private func setControlState(_ state: ControlChannelState, error: String? = nil, for address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        devices[idx].controlChannelState = state
        devices[idx].lastControlError = error
        devices[idx].isControlChannelReady = (state == .ready)
    }

    private func attachToConnectedDevice(_ btDevice: IOBluetoothDevice, announce: Bool, isFreshConnect: Bool) {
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

    private func fireConnectAnnouncementIfNeeded(for address: String) {
        guard !announcedOnCurrentConnection.contains(address),
              let device = devices.first(where: { $0.id == address && $0.isConnected }) else { return }
        announcedOnCurrentConnection.insert(address)
        pendingAnnounceTasks[address]?.cancel()
        pendingAnnounceTasks.removeValue(forKey: address)
        announcements.announceConnected(device: device)
    }

    public func reconnectControlChannel(for deviceID: String) {
        ackReconnectAttempts.removeValue(forKey: deviceID)
        performAutomaticControlReconnect(for: deviceID, logPrefix: "Manual control channel reconnect requested")
    }

    private func performAutomaticControlReconnect(for deviceID: String, logPrefix: String = "Automatic control channel reconnect") {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID), btDevice.isConnected() else { return }
        retryTasks[deviceID]?.cancel()
        retryTasks.removeValue(forKey: deviceID)
        retryAttempts[deviceID] = 0
        pendingModeTasks[deviceID]?.cancel()
        pendingModeTasks.removeValue(forKey: deviceID)
        clearChannelState(for: deviceID)
        diagnostics?.log("\(logPrefix) for \(deviceID)", category: .bluetooth)
        openControlChannel(for: btDevice, address: deviceID, isRetry: false)
    }

    private func openControlChannel(for btDevice: IOBluetoothDevice, address: String, isRetry: Bool) {
        guard !isSleeping else { return }
        if !isRetry {
            retryTasks[address]?.cancel()
            retryTasks.removeValue(forKey: address)
            retryAttempts[address] = 0
        }

        if let existing = monitoring.activeChannel(for: address), existing.isOpen() {
            setControlState(.ready, error: nil, for: address)
            enqueueInitialQueries(for: address, applyConnectPreference: false)
            return
        }

        let currentAttempt = retryAttempts[address] ?? 0
        setControlState(isRetry ? .retrying(attempt: max(1, currentAttempt)) : .connecting, error: nil, for: address)

        let isPixel = devices.first(where: { $0.id == address })?.isPixelBuds ?? false
        let name = devices.first(where: { $0.id == address })?.name ?? address
        let resolvedChannel: BluetoothRFCOMMChannelID?

        if isPixel {
            resolvedChannel = resolveRFCOMMChannelID(for: btDevice, uuids: [FastPairProtocol.serviceUUID])
        } else {
            resolvedChannel = resolveRFCOMMChannelID(
                for: btDevice,
                uuids: [MDRFrameCodec.serviceUUIDv2, MDRFrameCodec.serviceUUIDv1]
            )
        }

        guard let channelID = resolvedChannel else {
            btDevice.performSDPQuery(nil)
            diagnostics?.log("SDP record missing for \(name) — running active SDP query", category: .bluetooth)

            if !isPixel && currentAttempt >= 1 {
                diagnostics?.log(
                    "Trying fallback Sony RFCOMM channel \(Self.defaultSonyFallbackChannel) for \(name)",
                    category: .bluetooth,
                    level: .warning
                )
                openRFCOMM(on: btDevice, address: address, channelID: Self.defaultSonyFallbackChannel, isPixel: false)
                return
            }

            let reason = isPixel
                ? "Fast Pair service not discovered yet"
                : "Sony MDR service not discovered yet"
            statusMessage = isPixel ? "Discovering Pixel Buds Fast Pair service…" : "Discovering Sony MDR service…"
            scheduleRetry(for: address, reason: reason)
            return
        }

        openRFCOMM(on: btDevice, address: address, channelID: channelID, isPixel: isPixel)
    }

    private func openRFCOMM(
        on btDevice: IOBluetoothDevice,
        address: String,
        channelID: BluetoothRFCOMMChannelID,
        isPixel: Bool
    ) {
        var channel: IOBluetoothRFCOMMChannel?
        let result = btDevice.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
        if result == kIOReturnSuccess, let opened = channel {
            monitoring.setActiveChannel(opened, for: address)
            txSequence[address] = 0
            rxBuffers[address] = Data()
            txQueues[address] = []
            awaitingAck[address] = false
            consecutiveAckTimeouts[address] = 0
        } else {
            let reason = isPixel
                ? "Fast Pair channel busy — retry"
                : "RFCOMM busy — close Sound Connect on phone"
            diagnostics?.log(
                "openRFCOMMChannelAsync failed for \(address) ch=\(channelID) (status=\(result))",
                category: .bluetooth,
                level: .warning
            )
            scheduleRetry(for: address, reason: reason)
        }
    }

    private func scheduleRetry(for address: String, reason: String) {
        guard !isSleeping,
              let device = devices.first(where: { $0.id == address }),
              device.isConnected else {
            return
        }

        let nextAttempt = (retryAttempts[address] ?? 0) + 1
        guard nextAttempt <= Self.retryDelaysSeconds.count else {
            retryTasks[address]?.cancel()
            retryTasks.removeValue(forKey: address)
            setControlState(.failed(reason), error: reason, for: address)
            statusMessage = reason
            diagnostics?.log(
                "Control channel failed for \(device.name) after \(Self.retryDelaysSeconds.count) attempts: \(reason)",
                category: .bluetooth,
                level: .error
            )
            return
        }

        retryAttempts[address] = nextAttempt
        let delay = Self.retryDelaysSeconds[nextAttempt - 1]
        setControlState(.retrying(attempt: nextAttempt), error: nil, for: address)
        statusMessage = "Retrying \(device.name) (\(nextAttempt)/\(Self.retryDelaysSeconds.count))…"
        diagnostics?.log(
            "Retry \(nextAttempt)/\(Self.retryDelaysSeconds.count) for \(device.name) in \(delay)s (\(reason))",
            category: .bluetooth,
            level: .warning
        )

        retryTasks[address]?.cancel()
        retryTasks[address] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.isSleeping else { return }
            guard let btDevice = IOBluetoothDevice(addressString: address), btDevice.isConnected() else { return }
            self.openControlChannel(for: btDevice, address: address, isRetry: true)
        }
    }

    private func resolveRFCOMMChannelID(for btDevice: IOBluetoothDevice, uuids: [String]) -> BluetoothRFCOMMChannelID? {
        for uuidString in uuids {
            if let sdpUUID = makeSDPUUID(from: uuidString),
               let record = btDevice.getServiceRecord(for: sdpUUID) {
                var cid: BluetoothRFCOMMChannelID = 0
                if record.getRFCOMMChannelID(&cid) == kIOReturnSuccess {
                    if let addr = btDevice.addressString, let idx = devices.firstIndex(where: { $0.id == addr }) {
                        if !devices[idx].isPixelBuds && devices[idx].modelFamily != .wh1000xm6 {
                            devices[idx].protocolVersion = (uuidString == MDRFrameCodec.serviceUUIDv2) ? .v2 : .v1
                        }
                    }
                    return cid
                }
            }
        }
        return nil
    }

    private func makeSDPUUID(from uuidString: String) -> IOBluetoothSDPUUID? {
        guard let uuid = UUID(uuidString: uuidString) else { return nil }
        var bytes = uuid.uuid
        return withUnsafeBytes(of: &bytes) { IOBluetoothSDPUUID(bytes: $0.baseAddress, length: 16) }
    }

    public func connect(deviceID: String) {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID) else { return }
        statusMessage = "Connecting…"
        diagnostics?.log("Opening Bluetooth connection to \(deviceID)", category: .bluetooth)
        btDevice.openConnection()
    }

    public func disconnect(deviceID: String) {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID) else { return }
        clearDeviceConnectionState(for: deviceID)
        diagnostics?.log("Closing Bluetooth connection to \(deviceID)", category: .bluetooth)
        btDevice.closeConnection()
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
        guard let device = devices.first(where: { $0.id == deviceID }), device.isConnected else { return }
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
        devices[idx].noiseControlMode = mode
        devices[idx].ambientLevel = level
        devices[idx].focusOnVoice = voice

        if devices[idx].isPixelBuds {
            let packet = FastPairProtocol.setANCState(
                mode: mode,
                version: devices[idx].fastPairANCVersion,
                uiToggles: devices[idx].fastPairUIToggles,
                settableToggles: devices[idx].fastPairSettableToggles
            )
            writeRawData(packet, to: deviceID)
        } else {
            enqueueSonyPayload(
                MDRCommands.setNCASM(
                    mode: mode,
                    ambientLevel: level,
                    focusOnVoice: voice,
                    modelFamily: devices[idx].modelFamily
                ),
                to: deviceID
            )
        }
    }

    public func ringPixelBuds(mask: UInt8, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), devices[idx].isPixelBuds else { return }
        devices[idx].isRinging = (mask != 0x00)
        writeRawData(FastPairProtocol.ringDevice(mask: mask), to: deviceID)
    }

    public func setVolume(_ level: Int, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        let clamped = max(0, min(30, level))
        devices[idx].volume = clamped
        devices[idx].hasVolumeReading = true
        enqueueSonyPayload(MDRCommands.setVolume(clamped), to: deviceID)
    }

    public func setEQPreset(_ preset: EQPreset, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        devices[idx].eqPreset = preset
        enqueueSonyPayload(MDRCommands.setEQ(preset: preset), to: deviceID)
    }

    public func setSpeakToChat(_ enabled: Bool, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        devices[idx].speakToChatEnabled = enabled
        let payload = MDRCommands.setSpeakToChat(
            enabled: enabled,
            modelFamily: devices[idx].modelFamily,
            sensitivity: devices[idx].speakToChatSensitivity,
            timeout: devices[idx].speakToChatTimeout
        )
        enqueueSonyPayload(payload, to: deviceID)
    }

    public func setDSEEExtreme(_ enabled: Bool, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        devices[idx].dseeExtremeEnabled = enabled
        enqueueSonyPayload(MDRCommands.setDSEE(enabled: enabled), to: deviceID)
    }

    public func pollAllConnectedDevices() {
        guard !isSleeping else { return }
        updateBluetoothPowerState(triggerRefreshOnPowerUp: false)
        guard isBluetoothPoweredOn else { return }

        syncIOKitBatteryFallback()
        for device in devices where device.isConnected {
            if monitoring.activeChannel(for: device.id)?.isOpen() == true {
                enqueueStatePoll(for: device.id)
            } else if let btDevice = IOBluetoothDevice(addressString: device.id) {
                openControlChannel(for: btDevice, address: device.id, isRetry: false)
            }
        }
    }

    private func syncIOKitBatteryFallback() {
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
        for (id, snap) in snapshots {
            guard let idx = devices.firstIndex(where: { $0.id == id && $0.isConnected }),
                  devices[idx].batterySource != .rfcomm else {
                continue
            }

            var updated = false
            if devices[idx].formFactor == .earbuds {
                if let l = snap.left { devices[idx].battery.leftLevel = l; updated = true }
                if let r = snap.right { devices[idx].battery.rightLevel = r; updated = true }
                if let c = snap.cradle { devices[idx].battery.caseLevel = c; updated = true }
                if devices[idx].battery.leftLevel == nil && devices[idx].battery.rightLevel == nil,
                   let combined = snap.single {
                    devices[idx].battery.singleLevel = combined
                    updated = true
                }
            } else if let s = snap.single {
                devices[idx].battery.singleLevel = s
                updated = true
            }

            if updated {
                devices[idx].batterySource = .iokit
                devices[idx].lastUpdated = Date()
                evaluateLowBattery(forIndex: idx)
            }
        }
    }

    private func evaluateLowBattery(forIndex idx: Int) {
        guard settings.lowBatteryAlertEnabled else { return }
        let device = devices[idx]
        guard device.isConnected, let level = device.battery.lowestActiveLevel else { return }

        if device.battery.isAnyCharging || level >= settings.lowBatteryThreshold + 5 {
            if device.lowBatteryNotified {
                devices[idx].lowBatteryNotified = false
            }
            return
        }

        if level <= settings.lowBatteryThreshold && !device.lowBatteryNotified {
            devices[idx].lowBatteryNotified = true
            diagnostics?.log(
                "Low battery alert triggered for \(device.name) at \(level)% (threshold \(settings.lowBatteryThreshold)%)",
                category: .bluetooth,
                level: .warning
            )
            announcements.announceLowBattery(device: devices[idx], level: level)
        }
    }

    private func enqueueInitialQueries(for address: String, applyConnectPreference: Bool) {
        guard let device = devices.first(where: { $0.id == address }) else { return }
        if device.isPixelBuds {
            writeRawData(FastPairProtocol.requestActiveComponents(), to: address)
            writeRawData(FastPairProtocol.getANCState(), to: address)
        } else {
            enqueueSonyPayload(MDRCommands.initProtocolInfo(), to: address)
            enqueueSonyPayload(MDRCommands.initSupportFunction(), to: address)
            enqueueStatePoll(for: address)
        }

        guard applyConnectPreference else { return }
        let preference = settings.onConnectModePreference
        guard preference != .keepCurrent else { return }

        let targetMode: NoiseControlMode?
        switch preference {
        case .keepCurrent: targetMode = nil
        case .noiseCanceling: targetMode = .noiseCanceling
        case .ambientSound: targetMode = .ambientSound
        case .off: targetMode = .off
        }
        guard let mode = targetMode else { return }

        if device.isPixelBuds {
            // Give getANCState a brief window to populate Fast Pair version/toggle flags first.
            pendingModeTasks[address]?.cancel()
            pendingModeTasks[address] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, let self, !self.isSleeping else { return }
                guard let current = self.devices.first(where: { $0.id == address }),
                      current.isConnected, current.isControlChannelReady else {
                    return
                }
                self.diagnostics?.log(
                    "Applying on-connect mode preference (\(mode.label(for: current.modelFamily))) to \(current.name)",
                    category: .protocolLayer
                )
                self.setNoiseControl(mode: mode, for: address)
            }
        } else {
            diagnostics?.log(
                "Applying on-connect mode preference (\(mode.label(for: device.modelFamily))) to \(device.name)",
                category: .protocolLayer
            )
            setNoiseControl(mode: mode, for: address)
        }
    }

    private func enqueueStatePoll(for address: String) {
        guard let device = devices.first(where: { $0.id == address }) else { return }
        if device.isPixelBuds {
            writeRawData(FastPairProtocol.requestActiveComponents(), to: address)
            writeRawData(FastPairProtocol.getANCState(), to: address)
            return
        }
        if device.formFactor == .earbuds {
            enqueueSonyPayload(MDRCommands.getBattery(type: .leftRight, protocolVersion: device.protocolVersion), to: address)
            enqueueSonyPayload(MDRCommands.getBattery(type: .cradle, protocolVersion: device.protocolVersion), to: address)
        } else {
            enqueueSonyPayload(MDRCommands.getBattery(type: .single, protocolVersion: device.protocolVersion), to: address)
        }
        enqueueSonyPayload(MDRCommands.getNCASM(modelFamily: device.modelFamily), to: address)
        enqueueSonyPayload(MDRCommands.getVolume(), to: address)
        enqueueSonyPayload(MDRCommands.getDSEE(), to: address)
        enqueueSonyPayload(MDRCommands.getSpeakToChat(modelFamily: device.modelFamily), to: address)
        if device.modelFamily != .wh1000xm6 {
            enqueueSonyPayload(MDRCommands.getEQ(), to: address)
        }
    }

    private func enqueueSonyPayload(_ payload: [UInt8], to address: String, dataType: MDRDataType = .dataMDR) {
        guard monitoring.activeChannel(for: address)?.isOpen() == true else { return }
        var queue = txQueues[address] ?? []

        if let key = MDRCommands.coalescingKey(for: payload),
           let existingIndex = queue.firstIndex(where: { MDRCommands.coalescingKey(for: $0.1) == key }) {
            queue[existingIndex] = (dataType, payload)
        } else {
            queue.append((dataType, payload))
        }

        if queue.count > Self.maxTXQueueCount {
            let overflow = queue.count - Self.maxTXQueueCount
            queue.removeFirst(overflow)
            diagnostics?.log(
                "TX queue cap reached on \(address) — dropped \(overflow) oldest command(s)",
                category: .protocolLayer,
                level: .warning
            )
        }

        txQueues[address] = queue
        pumpSonyQueue(for: address)
    }

    private func pumpSonyQueue(for address: String) {
        guard awaitingAck[address] != true,
              let channel = monitoring.activeChannel(for: address),
              channel.isOpen(),
              var queue = txQueues[address],
              !queue.isEmpty else {
            return
        }

        let (dataType, payload) = queue.removeFirst()
        txQueues[address] = queue
        awaitingAck[address] = true

        let seq = txSequence[address] ?? 0
        txSequence[address] = 1 - (seq & 1)
        let encoded = MDRFrameCodec.encode(MDRFrame(dataType: dataType, sequenceNumber: seq, payload: payload))
        writeRawData(encoded, on: channel, address: address)

        ackTimeoutTasks[address]?.cancel()
        ackTimeoutTasks[address] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, !self.isSleeping else { return }
            self.awaitingAck[address] = false
            let timeouts = (self.consecutiveAckTimeouts[address] ?? 0) + 1
            self.consecutiveAckTimeouts[address] = timeouts

            if timeouts >= Self.maxConsecutiveAckTimeouts {
                self.consecutiveAckTimeouts[address] = 0
                let nextAckReconnect = (self.ackReconnectAttempts[address] ?? 0) + 1
                if nextAckReconnect > Self.maxAckReconnectAttempts {
                    self.clearChannelState(for: address)
                    let reason = "Control channel unresponsive (no ACK after \(Self.maxAckReconnectAttempts) reconnects)"
                    self.setControlState(.failed(reason), error: reason, for: address)
                    self.statusMessage = reason
                    self.diagnostics?.log(
                        "\(reason) on \(address)",
                        category: .protocolLayer,
                        level: .error
                    )
                    return
                }
                self.ackReconnectAttempts[address] = nextAckReconnect
                self.diagnostics?.log(
                    "\(timeouts) consecutive ACK timeouts on \(address) — reconnecting control channel (\(nextAckReconnect)/\(Self.maxAckReconnectAttempts))",
                    category: .protocolLayer,
                    level: .warning
                )
                self.performAutomaticControlReconnect(for: address)
                return
            }

            self.pumpSonyQueue(for: address)
        }
    }

    private func writeRawData(_ data: Data, to address: String) {
        guard let channel = monitoring.activeChannel(for: address), channel.isOpen() else { return }
        writeRawData(data, on: channel, address: address)
    }

    private func writeRawData(_ data: Data, on channel: IOBluetoothRFCOMMChannel, address: String) {
        guard !data.isEmpty, data.count <= Int(UInt16.max) else { return }
        monitoring.sweepStaleWriteBuffers(
            for: address,
            maxPending: Self.maxPendingWriteBuffers,
            maxAge: Self.maxWriteBufferAge
        )
        let box = WriteBufferBox(data: data, address: address)
        let token = monitoring.storeWriteBuffer(box)
        let refcon = UnsafeMutableRawPointer(bitPattern: token)
        let status = channel.writeAsync(box.pointer, length: UInt16(data.count), refcon: refcon)
        if status != kIOReturnSuccess {
            _ = monitoring.takeWriteBuffer(for: token)
            diagnostics?.log(
                "RFCOMM writeAsync failed on \(address) (status=\(status))",
                category: .protocolLayer,
                level: .warning
            )
            if !channel.isOpen() || status == kIOReturnNotOpen || status == kIOReturnOffline || status == kIOReturnNoDevice {
                clearChannelState(for: address)
                scheduleRetry(for: address, reason: "RFCOMM write failed (status \(status))")
            }
        }
    }

    private func applySony(event: MDRCommands.ParsedEvent, to address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        devices[idx].lastUpdated = Date()
        switch event {
        case let .singleBattery(level, charging):
            devices[idx].battery.singleLevel = level
            devices[idx].battery.singleCharging = charging
            devices[idx].batterySource = .rfcomm
            evaluateLowBattery(forIndex: idx)
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .dualBattery(left, leftCharging, right, rightCharging):
            devices[idx].battery.leftLevel = left
            devices[idx].battery.leftCharging = leftCharging
            devices[idx].battery.rightLevel = right
            devices[idx].battery.rightCharging = rightCharging
            devices[idx].batterySource = .rfcomm
            evaluateLowBattery(forIndex: idx)
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .cradleBattery(level, charging):
            devices[idx].battery.caseLevel = level
            devices[idx].battery.caseCharging = charging
            devices[idx].batterySource = .rfcomm
        case let .ncasm(mode, ambientLevel, focusOnVoice):
            devices[idx].noiseControlMode = mode
            devices[idx].ambientLevel = ambientLevel
            devices[idx].focusOnVoice = focusOnVoice
        case let .volume(level):
            devices[idx].volume = level
            devices[idx].hasVolumeReading = true
        case let .eqPreset(preset):
            devices[idx].eqPreset = preset
        case let .dseeExtreme(enabled):
            devices[idx].dseeExtremeEnabled = enabled
        case let .speakToChat(enabled, sensitivity, timeout):
            devices[idx].speakToChatEnabled = enabled
            if let sensitivity { devices[idx].speakToChatSensitivity = sensitivity }
            if let timeout { devices[idx].speakToChatTimeout = timeout }
        }
    }

    private func applyFastPair(event: FastPairProtocol.ParsedEvent, to address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        devices[idx].lastUpdated = Date()
        switch event {
        case let .battery(left, leftChg, right, rightChg, cradle, cradleChg):
            if let left { devices[idx].battery.leftLevel = left }
            devices[idx].battery.leftCharging = leftChg
            if let right { devices[idx].battery.rightLevel = right }
            devices[idx].battery.rightCharging = rightChg
            if let cradle {
                devices[idx].battery.caseLevel = cradle
                devices[idx].battery.caseCharging = cradleChg
            }
            devices[idx].batterySource = .rfcomm
            evaluateLowBattery(forIndex: idx)
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .remainingBatteryMinutes(mins):
            devices[idx].remainingBatteryMinutes = mins
        case let .activeComponents(leftActive, rightActive):
            devices[idx].leftBudActive = leftActive
            devices[idx].rightBudActive = rightActive
        case let .ancState(version, uiToggles, settableToggles, mode):
            devices[idx].fastPairANCVersion = version
            devices[idx].fastPairUIToggles = uiToggles
            devices[idx].fastPairSettableToggles = settableToggles
            devices[idx].noiseControlMode = mode
        case let .firmwareVersion(fw):
            devices[idx].firmwareVersion = fw
        }
    }
}

extension BluetoothManager: IOBluetoothRFCOMMChannelDelegate {
    nonisolated public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard let address = rfcommChannel?.getDevice()?.addressString else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.isSleeping else { return }
            if error == kIOReturnSuccess {
                self.retryTasks[address]?.cancel()
                self.retryTasks.removeValue(forKey: address)
                self.retryAttempts[address] = 0
                self.consecutiveAckTimeouts[address] = 0
                self.setControlState(.ready, error: nil, for: address)
                if let name = self.devices.first(where: { $0.id == address })?.name {
                    self.statusMessage = "\(name) ready"
                    self.diagnostics?.log("Control channel ready: \(name)", category: .bluetooth)
                }
                let shouldApplyPreference = self.pendingConnectPreference.remove(address) != nil
                self.enqueueInitialQueries(for: address, applyConnectPreference: shouldApplyPreference)
            } else {
                self.clearChannelState(for: address)
                self.diagnostics?.log(
                    "rfcommChannelOpenComplete failed on \(address) (status=\(error))",
                    category: .bluetooth,
                    level: .warning
                )
                self.scheduleRetry(for: address, reason: "Control channel open failed (status \(error))")
            }
        }
    }

    nonisolated public func rfcommChannelWriteComplete(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        refcon: UnsafeMutableRawPointer!,
        status error: IOReturn
    ) {
        guard let refcon else { return }
        let token = UInt(bitPattern: refcon)
        let box = monitoring.takeWriteBuffer(for: token)
        guard error != kIOReturnSuccess else { return }
        let address = box?.address ?? rfcommChannel?.getDevice()?.addressString
        Task { @MainActor [weak self] in
            guard let self, let address else { return }
            self.diagnostics?.log(
                "RFCOMM async write completed with error \(error) on \(address)",
                category: .protocolLayer,
                level: .warning
            )
            if self.monitoring.activeChannel(for: address)?.isOpen() == false {
                self.clearChannelState(for: address)
                self.scheduleRetry(for: address, reason: "RFCOMM write error (status \(error))")
            }
        }
    }

    nonisolated public func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        guard let address = rfcommChannel?.getDevice()?.addressString,
              let dataPointer,
              dataLength > 0 else {
            return
        }
        let chunk = Data(bytes: dataPointer, count: dataLength)
        Task { @MainActor [weak self] in
            guard let self, !self.isSleeping else { return }
            var buffer = self.rxBuffers[address] ?? Data()
            buffer.append(chunk)
            if buffer.count > Self.maxRXBufferBytes {
                buffer.removeFirst(buffer.count - Self.maxRXBufferBytes)
                self.diagnostics?.log(
                    "RX buffer exceeded \(Self.maxRXBufferBytes) bytes on \(address) — trimmed oldest bytes",
                    category: .protocolLayer,
                    level: .warning
                )
            }

            let isPixel = self.devices.first(where: { $0.id == address })?.isPixelBuds ?? false
            if isPixel {
                let packets = FastPairProtocol.extractPackets(from: &buffer)
                self.rxBuffers[address] = buffer
                for packet in packets {
                    if let event = FastPairProtocol.parse(packet) {
                        self.applyFastPair(event: event, to: address)
                    }
                }
            } else {
                let rawFrames = MDRFrameCodec.extractFrames(from: &buffer)
                self.rxBuffers[address] = buffer
                for raw in rawFrames {
                    guard let frame = try? MDRFrameCodec.decode(raw) else { continue }
                    self.ackReconnectAttempts[address] = 0
                    if frame.dataType == .ack {
                        self.ackTimeoutTasks[address]?.cancel()
                        self.ackTimeoutTasks.removeValue(forKey: address)
                        self.awaitingAck[address] = false
                        self.consecutiveAckTimeouts[address] = 0
                        self.pumpSonyQueue(for: address)
                        continue
                    }
                    if let channel = self.monitoring.activeChannel(for: address) {
                        self.writeRawData(
                            MDRFrameCodec.encode(MDRCommands.ackFrame(forReceivedSequence: frame.sequenceNumber)),
                            on: channel,
                            address: address
                        )
                    }
                    if frame.dataType == .dataMDR || frame.dataType == .dataMDRNo2,
                       let event = MDRCommands.parse(payload: frame.payload) {
                        self.applySony(event: event, to: address)
                    }
                }
            }
        }
    }

    nonisolated public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard let address = rfcommChannel?.getDevice()?.addressString else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.clearChannelState(for: address)
            guard let idx = self.devices.firstIndex(where: { $0.id == address }) else { return }
            self.devices[idx].isControlChannelReady = false
            self.devices[idx].controlChannelState = .disconnected
            self.devices[idx].isRinging = false
            self.diagnostics?.log("Control channel closed: \(self.devices[idx].name)", category: .bluetooth)
        }
    }
}
