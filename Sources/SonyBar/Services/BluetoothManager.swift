import Foundation
import IOBluetooth
import Combine

/// Monitors macOS Bluetooth connections for Sony WH-1000XM6, WF-1000 series,
/// and Google Pixel Buds (Pro 2, Pro, A-Series, 2a), managing both Sony MDR v1/v2
/// and Google Fast Pair Message Stream RFCOMM channels plus connection announcements.
@MainActor
public final class BluetoothManager: NSObject, ObservableObject {
    @Published public private(set) var devices: [SonyDevice] = []
    @Published public var selectedDeviceID: String?
    @Published public private(set) var statusMessage: String = "Scanning paired headphones…"

    private let announcements: AnnouncementService
    private let settings: AppSettings

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var activeChannels: [String: IOBluetoothRFCOMMChannel] = [:]
    private var rxBuffers: [String: Data] = [:]
    private var txSequence: [String: UInt8] = [:]

    private var txQueues: [String: [(MDRDataType, [UInt8])]] = [:]
    private var awaitingAck: [String: Bool] = [:]
    private var ackTimeoutTasks: [String: Task<Void, Never>] = [:]

    private var pendingAnnounceTasks: [String: Task<Void, Never>] = [:]
    private var announcedOnCurrentConnection: Set<String> = []
    private var pollTimer: Timer?

    public var hasConnectedDevice: Bool {
        devices.contains(where: { $0.isConnected })
    }

    public var selectedDevice: SonyDevice? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) { return match }
        return devices.first(where: { $0.isConnected }) ?? devices.first
    }

    public init(settings: AppSettings, announcements: AnnouncementService) {
        self.settings = settings
        self.announcements = announcements
        super.init()
        startMonitoring()
    }

    public func startMonitoring() {
        refreshPairedDevices(announceNewlyConnected: false)
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothConnect(_:device:))
        )
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollAllConnectedDevices() }
        }
    }

    public func refreshPairedDevices(announceNewlyConnected: Bool = false) {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            statusMessage = "No paired Bluetooth devices found."
            return
        }

        var discovered: [SonyDevice] = []
        for btDevice in paired {
            let name = btDevice.name ?? ""
            let classification = SonyDevice.classify(deviceName: name)
            guard classification.supported, let address = btDevice.addressString else { continue }

            let isConnected = btDevice.isConnected()
            if var existing = devices.first(where: { $0.id == address }) {
                let wasConnected = existing.isConnected
                existing.isConnected = isConnected
                existing.name = name
                discovered.append(existing)
                if isConnected && (!wasConnected || !existing.isControlChannelReady) {
                    attachToConnectedDevice(btDevice, announce: announceNewlyConnected && !wasConnected)
                }
            } else {
                let model = SonyDevice(
                    id: address, name: name, formFactor: classification.formFactor,
                    protocolVersion: classification.preferredProtocol, modelFamily: classification.modelFamily,
                    isConnected: isConnected
                )
                discovered.append(model)
                if isConnected { attachToConnectedDevice(btDevice, announce: announceNewlyConnected) }
            }
        }

        devices = discovered.sorted {
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name < $1.name
        }

        syncIOKitBatteryFallback()

        if selectedDeviceID == nil || !devices.contains(where: { $0.id == selectedDeviceID }) {
            selectedDeviceID = devices.first(where: { $0.isConnected })?.id ?? devices.first?.id
        }

        if devices.isEmpty {
            statusMessage = "Pair Sony WH/WF-1000 or Pixel Buds in Bluetooth Settings"
        } else if let active = selectedDevice, active.isConnected {
            statusMessage = active.isControlChannelReady ? "\(active.name) ready" : "\(active.name) connected"
        } else {
            statusMessage = "Waiting for headphones to connect"
        }
    }

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? ""
        let classification = SonyDevice.classify(deviceName: name)
        guard classification.supported, let address = device.addressString else { return }

        announcedOnCurrentConnection.remove(address)
        if let idx = devices.firstIndex(where: { $0.id == address }) {
            devices[idx].isConnected = true; devices[idx].name = name; devices[idx].lastUpdated = Date()
        } else {
            let newDevice = SonyDevice(
                id: address, name: name, formFactor: classification.formFactor,
                protocolVersion: classification.preferredProtocol, modelFamily: classification.modelFamily,
                isConnected: true
            )
            devices.insert(newDevice, at: 0)
        }
        selectedDeviceID = address
        statusMessage = "\(name) connected"
        attachToConnectedDevice(device, announce: true)
    }

    @objc private func handleBluetoothDisconnect(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        let name = device.name ?? "Headphones"

        pendingAnnounceTasks[address]?.cancel(); pendingAnnounceTasks.removeValue(forKey: address)
        announcedOnCurrentConnection.remove(address)
        clearChannelState(for: address)
        disconnectNotifications.removeValue(forKey: address)

        if let idx = devices.firstIndex(where: { $0.id == address }) {
            devices[idx].isConnected = false; devices[idx].isControlChannelReady = false
            devices[idx].isRinging = false; devices[idx].lastUpdated = Date()
        }
        if selectedDeviceID == address {
            selectedDeviceID = devices.first(where: { $0.isConnected })?.id ?? devices.first?.id
        }
        statusMessage = "\(name) disconnected"
        announcements.announceDisconnected(deviceName: name)
    }

    private func clearChannelState(for address: String) {
        ackTimeoutTasks[address]?.cancel(); ackTimeoutTasks.removeValue(forKey: address)
        txQueues.removeValue(forKey: address); awaitingAck[address] = false
        activeChannels[address]?.close(); activeChannels.removeValue(forKey: address)
        rxBuffers.removeValue(forKey: address)
    }

    private func attachToConnectedDevice(_ btDevice: IOBluetoothDevice, announce: Bool) {
        guard let address = btDevice.addressString else { return }
        disconnectNotifications[address]?.unregister()
        disconnectNotifications[address] = btDevice.register(
            forDisconnectNotification: self,
            selector: #selector(handleBluetoothDisconnect(_:device:))
        )
        openControlChannel(for: btDevice, address: address)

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
        pendingAnnounceTasks[address]?.cancel(); pendingAnnounceTasks.removeValue(forKey: address)
        announcements.announceConnected(device: device)
    }

    public func reconnectControlChannel(for deviceID: String) {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID), btDevice.isConnected() else { return }
        clearChannelState(for: deviceID)
        openControlChannel(for: btDevice, address: deviceID)
    }

    private func openControlChannel(for btDevice: IOBluetoothDevice, address: String) {
        if let existing = activeChannels[address], existing.isOpen() {
            enqueueInitialQueries(for: address)
            return
        }

        let isPixel = devices.first(where: { $0.id == address })?.isPixelBuds ?? false
        let resolvedChannel: BluetoothRFCOMMChannelID?
        if isPixel {
            resolvedChannel = resolveRFCOMMChannelID(for: btDevice, uuids: [FastPairProtocol.serviceUUID])
            if resolvedChannel == nil {
                btDevice.performSDPQuery(nil)
                statusMessage = "Discovering Pixel Buds Fast Pair service…"
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self, let retryDev = IOBluetoothDevice(addressString: address), retryDev.isConnected() else { return }
                    if let cid = self.resolveRFCOMMChannelID(for: retryDev, uuids: [FastPairProtocol.serviceUUID]) {
                        self.openRFCOMM(on: retryDev, address: address, channelID: cid, isPixel: true)
                    }
                }
                return
            }
        } else {
            resolvedChannel = resolveRFCOMMChannelID(for: btDevice, uuids: [MDRFrameCodec.serviceUUIDv2, MDRFrameCodec.serviceUUIDv1]) ?? 9
        }

        guard let channelID = resolvedChannel else { return }
        openRFCOMM(on: btDevice, address: address, channelID: channelID, isPixel: isPixel)
    }

    private func openRFCOMM(on btDevice: IOBluetoothDevice, address: String, channelID: BluetoothRFCOMMChannelID, isPixel: Bool) {
        var channel: IOBluetoothRFCOMMChannel?
        let result = btDevice.openRFCOMMChannelAsync(&channel, withChannelID: channelID, delegate: self)
        if result == kIOReturnSuccess, let opened = channel {
            activeChannels[address] = opened
            txSequence[address] = 0; rxBuffers[address] = Data()
            txQueues[address] = []; awaitingAck[address] = false
        } else {
            statusMessage = isPixel ? "Fast Pair channel busy — retry" : "RFCOMM busy — close Sound Connect on phone"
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
        statusMessage = "Connecting…"; btDevice.openConnection()
    }

    public func disconnect(deviceID: String) {
        guard let btDevice = IOBluetoothDevice(addressString: deviceID) else { return }
        clearChannelState(for: deviceID); btDevice.closeConnection()
    }

    public func announceCurrentStatus(for deviceID: String) {
        guard let device = devices.first(where: { $0.id == deviceID }) else { return }
        device.isConnected ? announcements.announceConnected(device: device) : announcements.announceDisconnected(deviceName: device.name)
    }

    public func setNoiseControl(mode: NoiseControlMode, ambientLevel: Int? = nil, focusOnVoice: Bool? = nil, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        let level = ambientLevel ?? devices[idx].ambientLevel
        let voice = focusOnVoice ?? devices[idx].focusOnVoice
        devices[idx].noiseControlMode = mode; devices[idx].ambientLevel = level; devices[idx].focusOnVoice = voice

        if devices[idx].isPixelBuds {
            let packet = FastPairProtocol.setANCState(
                mode: mode, version: devices[idx].fastPairANCVersion,
                uiToggles: devices[idx].fastPairUIToggles, settableToggles: devices[idx].fastPairSettableToggles
            )
            writeRawData(packet, to: deviceID)
        } else {
            enqueueSonyPayload(MDRCommands.setNCASM(mode: mode, ambientLevel: level, focusOnVoice: voice, modelFamily: devices[idx].modelFamily), to: deviceID)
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
        devices[idx].volume = clamped; devices[idx].hasVolumeReading = true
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
            enabled: enabled, modelFamily: devices[idx].modelFamily,
            sensitivity: devices[idx].speakToChatSensitivity, timeout: devices[idx].speakToChatTimeout
        )
        enqueueSonyPayload(payload, to: deviceID)
    }

    public func setDSEEExtreme(_ enabled: Bool, for deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }), !devices[idx].isPixelBuds else { return }
        devices[idx].dseeExtremeEnabled = enabled
        enqueueSonyPayload(MDRCommands.setDSEE(enabled: enabled), to: deviceID)
    }

    public func pollAllConnectedDevices() {
        syncIOKitBatteryFallback()
        for device in devices where device.isConnected {
            if activeChannels[device.id]?.isOpen() == true { enqueueStatePoll(for: device.id) }
            else if let btDevice = IOBluetoothDevice(addressString: device.id) { openControlChannel(for: btDevice, address: device.id) }
        }
    }

    private func syncIOKitBatteryFallback() {
        for idx in devices.indices where devices[idx].isConnected {
            guard let snap = IOKitBatteryReader.readBattery(matchingAddress: devices[idx].id, deviceName: devices[idx].name) else { continue }
            if devices[idx].formFactor == .earbuds {
                if devices[idx].battery.leftLevel == nil, let l = snap.left { devices[idx].battery.leftLevel = l }
                if devices[idx].battery.rightLevel == nil, let r = snap.right { devices[idx].battery.rightLevel = r }
                if devices[idx].battery.caseLevel == nil, let c = snap.cradle { devices[idx].battery.caseLevel = c }
                if devices[idx].battery.leftLevel == nil && devices[idx].battery.rightLevel == nil, let combined = snap.single {
                    devices[idx].battery.singleLevel = combined
                }
            } else if devices[idx].battery.singleLevel == nil, let s = snap.single {
                devices[idx].battery.singleLevel = s
            }
        }
    }

    private func enqueueInitialQueries(for address: String) {
        guard let device = devices.first(where: { $0.id == address }) else { return }
        if device.isPixelBuds {
            writeRawData(FastPairProtocol.requestActiveComponents(), to: address)
            writeRawData(FastPairProtocol.getANCState(), to: address)
        } else {
            enqueueSonyPayload(MDRCommands.initProtocolInfo(), to: address)
            enqueueSonyPayload(MDRCommands.initSupportFunction(), to: address)
            enqueueStatePoll(for: address)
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
        if device.modelFamily != .wh1000xm6 { enqueueSonyPayload(MDRCommands.getEQ(), to: address) }
    }

    private func enqueueSonyPayload(_ payload: [UInt8], to address: String, dataType: MDRDataType = .dataMDR) {
        guard activeChannels[address]?.isOpen() == true else { return }
        var queue = txQueues[address] ?? []; queue.append((dataType, payload)); txQueues[address] = queue
        pumpSonyQueue(for: address)
    }

    private func pumpSonyQueue(for address: String) {
        guard awaitingAck[address] != true, let channel = activeChannels[address], channel.isOpen(),
              var queue = txQueues[address], !queue.isEmpty else { return }
        let (dataType, payload) = queue.removeFirst(); txQueues[address] = queue; awaitingAck[address] = true
        let seq = txSequence[address] ?? 0; txSequence[address] = 1 - (seq & 1)
        writeRawData(MDRFrameCodec.encode(MDRFrame(dataType: dataType, sequenceNumber: seq, payload: payload)), on: channel)
        ackTimeoutTasks[address]?.cancel()
        ackTimeoutTasks[address] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            self.awaitingAck[address] = false; self.pumpSonyQueue(for: address)
        }
    }

    private func writeRawData(_ data: Data, to address: String) {
        guard let channel = activeChannels[address], channel.isOpen() else { return }
        writeRawData(data, on: channel)
    }

    private func writeRawData(_ data: Data, on channel: IOBluetoothRFCOMMChannel) {
        var mutable = data; let length = UInt16(mutable.count)
        mutable.withUnsafeMutableBytes { if let ptr = $0.baseAddress { _ = channel.writeSync(ptr, length: length) } }
    }

    private func applySony(event: MDRCommands.ParsedEvent, to address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        devices[idx].lastUpdated = Date()
        switch event {
        case let .singleBattery(level, charging):
            devices[idx].battery.singleLevel = level; devices[idx].battery.singleCharging = charging
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .dualBattery(left, leftCharging, right, rightCharging):
            devices[idx].battery.leftLevel = left; devices[idx].battery.leftCharging = leftCharging
            devices[idx].battery.rightLevel = right; devices[idx].battery.rightCharging = rightCharging
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .cradleBattery(level, charging):
            devices[idx].battery.caseLevel = level; devices[idx].battery.caseCharging = charging
        case let .ncasm(mode, ambientLevel, focusOnVoice):
            devices[idx].noiseControlMode = mode; devices[idx].ambientLevel = ambientLevel; devices[idx].focusOnVoice = focusOnVoice
        case let .volume(level):
            devices[idx].volume = level; devices[idx].hasVolumeReading = true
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
            if let left { devices[idx].battery.leftLevel = left }; devices[idx].battery.leftCharging = leftChg
            if let right { devices[idx].battery.rightLevel = right }; devices[idx].battery.rightCharging = rightChg
            if let cradle { devices[idx].battery.caseLevel = cradle; devices[idx].battery.caseCharging = cradleChg }
            if pendingAnnounceTasks[address] != nil { fireConnectAnnouncementIfNeeded(for: address) }
        case let .remainingBatteryMinutes(mins): devices[idx].remainingBatteryMinutes = mins
        case let .activeComponents(leftActive, rightActive): devices[idx].leftBudActive = leftActive; devices[idx].rightBudActive = rightActive
        case let .ancState(version, uiToggles, settableToggles, mode):
            devices[idx].fastPairANCVersion = version; devices[idx].fastPairUIToggles = uiToggles
            devices[idx].fastPairSettableToggles = settableToggles; devices[idx].noiseControlMode = mode
        case let .firmwareVersion(fw): devices[idx].firmwareVersion = fw
        }
    }
}

extension BluetoothManager: IOBluetoothRFCOMMChannelDelegate {
    nonisolated public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard let address = rfcommChannel?.getDevice()?.addressString else { return }
        Task { @MainActor in
            if error == kIOReturnSuccess {
                if let idx = self.devices.firstIndex(where: { $0.id == address }) {
                    self.devices[idx].isControlChannelReady = true
                    self.statusMessage = "\(self.devices[idx].name) ready"
                }
                self.enqueueInitialQueries(for: address)
            } else {
                self.statusMessage = "Control channel open failed — retry"
            }
        }
    }

    nonisolated public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let address = rfcommChannel?.getDevice()?.addressString, let dataPointer, dataLength > 0 else { return }
        let chunk = Data(bytes: dataPointer, count: dataLength)
        Task { @MainActor in
            var buffer = self.rxBuffers[address] ?? Data(); buffer.append(chunk)
            let isPixel = self.devices.first(where: { $0.id == address })?.isPixelBuds ?? false
            if isPixel {
                let packets = FastPairProtocol.extractPackets(from: &buffer); self.rxBuffers[address] = buffer
                for packet in packets { if let event = FastPairProtocol.parse(packet) { self.applyFastPair(event: event, to: address) } }
            } else {
                let rawFrames = MDRFrameCodec.extractFrames(from: &buffer); self.rxBuffers[address] = buffer
                for raw in rawFrames {
                    guard let frame = try? MDRFrameCodec.decode(raw) else { continue }
                    if frame.dataType == .ack {
                        self.ackTimeoutTasks[address]?.cancel(); self.awaitingAck[address] = false; self.pumpSonyQueue(for: address); continue
                    }
                    if let channel = self.activeChannels[address] {
                        self.writeRawData(MDRFrameCodec.encode(MDRCommands.ackFrame(forReceivedSequence: frame.sequenceNumber)), on: channel)
                    }
                    if frame.dataType == .dataMDR || frame.dataType == .dataMDRNo2, let event = MDRCommands.parse(payload: frame.payload) {
                        self.applySony(event: event, to: address)
                    }
                }
            }
        }
    }

    nonisolated public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard let address = rfcommChannel?.getDevice()?.addressString else { return }
        Task { @MainActor in
            self.clearChannelState(for: address)
            if let idx = self.devices.firstIndex(where: { $0.id == address }) {
                self.devices[idx].isControlChannelReady = false; self.devices[idx].isRinging = false
            }
        }
    }
}
