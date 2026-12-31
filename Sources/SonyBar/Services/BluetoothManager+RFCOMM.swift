import Foundation
import AppKit
import IOBluetooth
import IOKit

// MARK: - RFCOMM Transport, Storage, Protocol Queues & Delegate

extension BluetoothManager {
    /// Heap-allocated buffer kept alive until `rfcommChannelWriteComplete` fires so
    /// `writeAsync` always reads pinned memory.
    final class WriteBufferBox: @unchecked Sendable {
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
    final class MonitoringStorage: @unchecked Sendable {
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

    func performAutomaticControlReconnect(for deviceID: String, logPrefix: String = "Automatic control channel reconnect") {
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

    func openControlChannel(for btDevice: IOBluetoothDevice, address: String, isRetry: Bool) {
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

        let device = devices.first(where: { $0.id == address })
        let isPixel = device?.isPixelBuds ?? false
        let name = device?.name ?? address
        let resolvedChannel: BluetoothRFCOMMChannelID?

        if isPixel {
            resolvedChannel = resolveRFCOMMChannelID(for: btDevice, uuids: [FastPairProtocol.serviceUUID])
        } else if device?.protocolVersion == .v1 || device?.modelFamily == .v1Legacy {
            resolvedChannel = resolveRFCOMMChannelID(
                for: btDevice,
                uuids: [MDRFrameCodec.serviceUUIDv1, MDRFrameCodec.serviceUUIDv2]
            )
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
            setStatusMessage(isPixel ? "Discovering Pixel Buds Fast Pair service…" : "Discovering Sony MDR service…")
            scheduleRetry(for: address, reason: reason)
            return
        }

        openRFCOMM(on: btDevice, address: address, channelID: channelID, isPixel: isPixel)
    }

    func openRFCOMM(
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
            txQueues[address] = MDRTXQueue(maxCount: Self.maxTXQueueCount)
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

    func scheduleRetry(for address: String, reason: String) {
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
            setStatusMessage(reason)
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
        setStatusMessage("Retrying \(device.name) (\(nextAttempt)/\(Self.retryDelaysSeconds.count))…")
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

    func resolveRFCOMMChannelID(for btDevice: IOBluetoothDevice, uuids: [String]) -> BluetoothRFCOMMChannelID? {
        for uuidString in uuids {
            if let sdpUUID = makeSDPUUID(from: uuidString),
               let record = btDevice.getServiceRecord(for: sdpUUID) {
                var cid: BluetoothRFCOMMChannelID = 0
                if record.getRFCOMMChannelID(&cid) == kIOReturnSuccess {
                    if let addr = btDevice.addressString {
                        mutateDevice(id: addr) { device in
                            guard !device.isPixelBuds && device.modelFamily != .wh1000xm6 else { return }
                            if uuidString == MDRFrameCodec.serviceUUIDv1 {
                                device.protocolVersion = .v1
                                device.modelFamily = .v1Legacy
                            } else if uuidString == MDRFrameCodec.serviceUUIDv2 {
                                device.protocolVersion = .v2
                                device.modelFamily = .v2Standard
                            }
                        }
                    }
                    return cid
                }
            }
        }
        return nil
    }

    func makeSDPUUID(from uuidString: String) -> IOBluetoothSDPUUID? {
        guard let uuid = UUID(uuidString: uuidString) else { return nil }
        var bytes = uuid.uuid
        return withUnsafeBytes(of: &bytes) { IOBluetoothSDPUUID(bytes: $0.baseAddress, length: 16) }
    }

    func enqueueInitialQueries(for address: String, applyConnectPreference: Bool) {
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
        guard preference != .keepCurrent, device.capabilities.supportsNoiseControl else { return }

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

    func enqueueStatePoll(for address: String) {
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

        let caps = device.capabilities
        if caps.supportsNoiseControl {
            enqueueSonyPayload(MDRCommands.getNCASM(modelFamily: device.modelFamily), to: address)
        }
        if caps.supportsHeadphoneVolume {
            enqueueSonyPayload(MDRCommands.getVolume(), to: address)
        }
        if caps.supportsDSEE {
            enqueueSonyPayload(MDRCommands.getDSEE(), to: address)
        }
        if caps.supportsSpeakToChat {
            enqueueSonyPayload(MDRCommands.getSpeakToChat(modelFamily: device.modelFamily), to: address)
        }
        if caps.supportsEQ {
            enqueueSonyPayload(MDRCommands.getEQ(), to: address)
        }
    }

    func enqueueSonyPayload(_ payload: [UInt8], to address: String, dataType: MDRDataType = .dataMDR) {
        guard monitoring.activeChannel(for: address)?.isOpen() == true else { return }
        var queue = txQueues[address] ?? MDRTXQueue(maxCount: Self.maxTXQueueCount)
        let dropped = queue.enqueue(dataType: dataType, payload: payload)
        if dropped > 0 {
            diagnostics?.log(
                "TX queue cap reached on \(address) — dropped \(dropped) oldest command(s)",
                category: .protocolLayer,
                level: .warning
            )
        }
        txQueues[address] = queue
        pumpSonyQueue(for: address)
    }

    func pumpSonyQueue(for address: String) {
        guard awaitingAck[address] != true,
              let channel = monitoring.activeChannel(for: address),
              channel.isOpen(),
              var queue = txQueues[address],
              let (dataType, payload) = queue.dequeue() else {
            return
        }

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
                    self.setStatusMessage(reason)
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

    func writeRawData(_ data: Data, to address: String) {
        guard let channel = monitoring.activeChannel(for: address), channel.isOpen() else { return }
        writeRawData(data, on: channel, address: address)
    }

    func writeRawData(_ data: Data, on channel: IOBluetoothRFCOMMChannel, address: String) {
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

    func applySony(event: MDRCommands.ParsedEvent, to address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        var shouldEvaluateBattery = false
        var shouldFireAnnouncement = false

        switch event {
        case let .protocolInfo(major, minor):
            let name = devices[idx].name
            diagnostics?.log("Sony MDR protocol info for \(name): v\(major).\(minor)", category: .protocolLayer)
            return
        case let .singleBattery(level, charging):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.battery.singleLevel = level
                device.battery.singleCharging = charging
                device.batterySource = .rfcomm
            }
            shouldEvaluateBattery = true
            shouldFireAnnouncement = pendingAnnounceTasks[address] != nil
        case let .dualBattery(left, leftCharging, right, rightCharging):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.battery.leftLevel = left
                device.battery.leftCharging = leftCharging
                device.battery.rightLevel = right
                device.battery.rightCharging = rightCharging
                device.batterySource = .rfcomm
            }
            shouldEvaluateBattery = true
            shouldFireAnnouncement = pendingAnnounceTasks[address] != nil
        case let .cradleBattery(level, charging):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.battery.caseLevel = level
                device.battery.caseCharging = charging
                device.batterySource = .rfcomm
            }
        case let .ncasm(mode, ambientLevel, focusOnVoice):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.noiseControlMode = mode
                device.ambientLevel = ambientLevel
                device.focusOnVoice = focusOnVoice
            }
        case let .volume(level):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.volume = level
                device.hasVolumeReading = true
            }
        case let .eqPreset(preset):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.eqPreset = preset
            }
        case let .dseeExtreme(enabled):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.dseeExtremeEnabled = enabled
            }
        case let .speakToChat(enabled, sensitivity, timeout):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.speakToChatEnabled = enabled
                if let sensitivity { device.speakToChatSensitivity = sensitivity }
                if let timeout { device.speakToChatTimeout = timeout }
            }
        }

        if shouldEvaluateBattery {
            evaluateLowBattery(forID: address)
        }
        if shouldFireAnnouncement {
            fireConnectAnnouncementIfNeeded(for: address)
        }
    }

    func applyFastPair(event: FastPairProtocol.ParsedEvent, to address: String) {
        guard let idx = devices.firstIndex(where: { $0.id == address }) else { return }
        var shouldEvaluateBattery = false
        var shouldFireAnnouncement = false

        switch event {
        case let .battery(left, leftChg, right, rightChg, cradle, cradleChg):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                if let left { device.battery.leftLevel = left }
                device.battery.leftCharging = leftChg
                if let right { device.battery.rightLevel = right }
                device.battery.rightCharging = rightChg
                if let cradle {
                    device.battery.caseLevel = cradle
                    device.battery.caseCharging = cradleChg
                }
                device.batterySource = .rfcomm
            }
            shouldEvaluateBattery = true
            shouldFireAnnouncement = pendingAnnounceTasks[address] != nil
        case let .remainingBatteryMinutes(mins):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.remainingBatteryMinutes = mins
            }
        case let .activeComponents(leftActive, rightActive):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.leftBudActive = leftActive
                device.rightBudActive = rightActive
            }
        case let .ancState(version, uiToggles, settableToggles, mode):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.fastPairANCVersion = version
                device.fastPairUIToggles = uiToggles
                device.fastPairSettableToggles = settableToggles
                device.noiseControlMode = mode
            }
        case let .firmwareVersion(fw):
            mutateDevice(at: idx) { device in
                device.lastUpdated = Date()
                device.firmwareVersion = fw
            }
        }

        if shouldEvaluateBattery {
            evaluateLowBattery(forID: address)
        }
        if shouldFireAnnouncement {
            fireConnectAnnouncementIfNeeded(for: address)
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
                    self.setStatusMessage("\(name) ready")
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
            let name = self.devices[idx].name
            self.mutateDevice(at: idx) { device in
                device.isControlChannelReady = false
                device.controlChannelState = .disconnected
                device.isRinging = false
            }
            self.diagnostics?.log("Control channel closed: \(name)", category: .bluetooth)
        }
    }
}
