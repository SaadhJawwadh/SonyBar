import Foundation
import Testing
@testable import SonyBar

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]

    static func register(slug: String, handler: @escaping Handler) {
        lock.withLock {
            handlers[slug] = handler
        }
    }

    static func unregister(slug: String) {
        _ = lock.withLock {
            handlers.removeValue(forKey: slug)
        }
    }

    private static func handler(for url: URL?) -> Handler? {
        guard let path = url?.path else { return nil }
        return lock.withLock {
            for (slug, handler) in handlers where path.contains("/repos/\(slug)/") {
                return handler
            }
            return nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        handler(for: request.url) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler(for: request.url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suite = "com.sonybar.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    return (defaults, suite)
}

@Suite("Services, Settings, Presentation & OTA Integration Tests")
struct ServicesTests {
    @Test("AppSettings clamps ranges, migrates legacy showBatteryInMenuBar, and persists ETag endpoint")
    @MainActor
    func appSettingsBehavior() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: "sonybar.showBatteryInMenuBar")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.menuBarDisplayStyle == .iconOnly)
        #expect(settings.showBatteryInMenuBar == false)

        settings.showBatteryInMenuBar = true
        #expect(settings.menuBarDisplayStyle == .iconAndBattery)
        #expect(settings.showBatteryInMenuBar == true)

        settings.menuBarDisplayStyle = .compact
        #expect(settings.showBatteryInMenuBar == true)

        settings.speechRate = 0.1
        #expect(settings.speechRate == 0.35)
        settings.speechRate = 1.5
        #expect(settings.speechRate == 0.65)

        settings.speechVolume = 0.0
        #expect(settings.speechVolume == 0.2)
        settings.speechVolume = 2.0
        #expect(settings.speechVolume == 1.0)

        settings.lowBatteryThreshold = 2
        #expect(settings.lowBatteryThreshold == 10)
        settings.lowBatteryThreshold = 90
        #expect(settings.lowBatteryThreshold == 30)

        settings.lastUpdateETag = "\"abc123\""
        settings.lastUpdateETagEndpoint = "https://api.github.com/repos/SaadhJawwadh/SonyBar/releases/latest"

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.lastUpdateETag == "\"abc123\"")
        #expect(reloaded.lastUpdateETagEndpoint == "https://api.github.com/repos/SaadhJawwadh/SonyBar/releases/latest")
    }

    @Test("DiagnosticsLogger enforces ring buffer cap, clears, and exports report")
    @MainActor
    func diagnosticsLoggerBehavior() {
        let logger = DiagnosticsLogger(maxEntries: 3)
        logger.log("one", category: .bluetooth)
        logger.log("two", category: .protocolLayer, level: .warning)
        logger.log("three", category: .audio)
        logger.log("four", category: .updater, level: .error)

        #expect(logger.entries.count == 3)
        #expect(logger.entries.map(\.message) == ["two", "three", "four"])

        let device = SonyDevice(id: "AA:BB:CC:DD:EE:FF", name: "WH-1000XM6", formFactor: .overEar, isConnected: true)
        let report = logger.exportReport(appVersion: "1.5.4", devices: [device], bluetoothPoweredOn: true)
        #expect(report.contains("App Version: 1.5.4"))
        #expect(report.contains("WH-1000XM6"))
        #expect(report.contains("[ERROR] [OTA] four"))
        #expect(!report.contains("[BT] one"))

        logger.clear()
        #expect(logger.entries.isEmpty)
    }

    @Test("IOKitBatteryReader helper normalizes MAC addresses and rejects generic names")
    func iokitHelpers() {
        #expect(IOKitBatteryReader.normalizeMAC(" ac:80-0a 12:34:56 ") == "AC800A123456")
        #expect(IOKitBatteryReader.namesMatch(entryName: "wh-1000xm6", targetName: "my wh-1000xm6") == true)
        #expect(IOKitBatteryReader.namesMatch(entryName: "sony", targetName: "sony wh-1000xm6") == false)
        #expect(IOKitBatteryReader.namesMatch(entryName: "pixel buds", targetName: "pixel buds pro 2") == false)
    }

    @Test("AnnouncementService.friendlySpokenName formats models cleanly without doubled brand prefixes")
    func friendlySpokenNames() {
        #expect(AnnouncementService.friendlySpokenName(for: "WH-1000XM6") == "Sony W H 1000 X M 6")
        #expect(AnnouncementService.friendlySpokenName(for: "Sony WH-1000XM6") == "Sony W H 1000 X M 6")
        #expect(AnnouncementService.friendlySpokenName(for: "LinkBuds S") == "Sony LinkBuds S")
        #expect(AnnouncementService.friendlySpokenName(for: "Sony LinkBuds Fit") == "Sony LinkBuds Fit")
        #expect(AnnouncementService.friendlySpokenName(for: "ULT WEAR") == "Sony Ult Wear")
        #expect(AnnouncementService.friendlySpokenName(for: "Google Pixel Buds Pro 2") == "Google Pixel Buds Pro 2")
    }

    @Test("StatusBarPopoverController.makePresentation ignores non-menu-bar telemetry changes")
    @MainActor
    func statusItemPresentationDiffing() {
        var device = SonyDevice(id: "11:22:33:44:55:66", name: "WH-1000XM6", formFactor: .overEar, isConnected: true)
        device.battery.singleLevel = 80

        let initial = StatusBarPopoverController.makePresentation(
            devices: [device],
            selectedDeviceID: device.id,
            style: .iconAndBattery,
            hideIconWhenDisconnected: true,
            forceRevealMenuBar: false
        )

        var updated = device
        updated.volume = 25
        updated.noiseControlMode = .ambientSound
        updated.lastUpdated = Date().addingTimeInterval(60)

        let afterNonMenuBarChange = StatusBarPopoverController.makePresentation(
            devices: [updated],
            selectedDeviceID: updated.id,
            style: .iconAndBattery,
            hideIconWhenDisconnected: true,
            forceRevealMenuBar: false
        )
        #expect(initial == afterNonMenuBarChange)

        var batteryChanged = updated
        batteryChanged.battery.singleLevel = 79
        let afterBatteryChange = StatusBarPopoverController.makePresentation(
            devices: [batteryChanged],
            selectedDeviceID: batteryChanged.id,
            style: .iconAndBattery,
            hideIconWhenDisconnected: true,
            forceRevealMenuBar: false
        )
        #expect(initial != afterBatteryChange)

        var chargingChanged = batteryChanged
        chargingChanged.battery.singleCharging = true
        let afterChargingChange = StatusBarPopoverController.makePresentation(
            devices: [chargingChanged],
            selectedDeviceID: chargingChanged.id,
            style: .iconAndBattery,
            hideIconWhenDisconnected: true,
            forceRevealMenuBar: false
        )
        #expect(afterBatteryChange != afterChargingChange)
    }

    @Test("UpdateService validates staged bundle versions strictly")
    func validateStagedBundleVersion() throws {
        let current = try #require(SemanticVersion("1.5.4"))
        let expected = try #require(SemanticVersion("1.6.0"))
        let older = try #require(SemanticVersion("1.5.0"))

        #expect(UpdateService.validateStagedBundleVersion(rawVersion: "1.6.0", expectedVersion: expected, currentVersion: current) == true)
        #expect(UpdateService.validateStagedBundleVersion(rawVersion: "1.5.9", expectedVersion: expected, currentVersion: current) == false)
        #expect(UpdateService.validateStagedBundleVersion(rawVersion: nil, expectedVersion: expected, currentVersion: current) == false)
        #expect(UpdateService.validateStagedBundleVersion(rawVersion: "1.5.4", expectedVersion: current, currentVersion: current) == false)
        #expect(UpdateService.validateStagedBundleVersion(rawVersion: "1.5.0", expectedVersion: older, currentVersion: current) == false)
    }

    @Test("UpdateService persists ETag endpoint, sends If-None-Match on background check, and handles 304")
    @MainActor
    func updateServiceETagRoundTrip() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let slug = "testowner/sonybar-etag-\(UUID().uuidString.prefix(8))"
        let receivedIfNoneMatch = LockedBox<[String?]>([])
        let callCount = LockedBox(0)

        let payload = """
        {
          "tag_name": "v1.6.0",
          "name": "SonyBar 1.6.0",
          "body": "Test release",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/\(slug)/releases/tag/v1.6.0",
          "assets": []
        }
        """

        MockURLProtocol.register(slug: slug) { request in
            receivedIfNoneMatch.withValue { $0.append(request.value(forHTTPHeaderField: "If-None-Match")) }
            let count = callCount.withValue { val -> Int in
                val += 1
                return val
            }
            let url = request.url!
            if count == 1 {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["ETag": "\"etag-v160\""]
                )!
                return (response, Data(payload.utf8))
            } else {
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: 304,
                    httpVersion: "HTTP/1.1",
                    headerFields: nil
                )!
                return (response, Data())
            }
        }
        defer { MockURLProtocol.unregister(slug: slug) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]

        let settings = AppSettings(defaults: defaults)
        let updater = UpdateService(
            settings: settings,
            currentVersionString: "1.5.4",
            repositorySlug: slug,
            apiSessionConfiguration: config
        )
        defer { updater.invalidate() }

        updater.checkForUpdates(userInitiated: true)
        for _ in 0..<40 {
            if case .available = updater.state { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .available(let release) = updater.state else {
            Issue.record("Expected .available state, got \(updater.state)")
            return
        }
        #expect(release.version == SemanticVersion(major: 1, minor: 6, patch: 0))
        #expect(settings.lastUpdateETag == "\"etag-v160\"")
        #expect(settings.lastUpdateETagEndpoint == "https://api.github.com/repos/\(slug)/releases/latest")

        // Background check with persisted ETag sends If-None-Match and keeps update state on 304.
        updater.checkForUpdates(userInitiated: false)
        for _ in 0..<40 {
            if receivedIfNoneMatch.withValue({ $0.count }) >= 2 { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(50))

        let headers = receivedIfNoneMatch.withValue { $0 }
        #expect(headers.count == 2)
        #expect(headers[0] == nil)
        #expect(headers[1] == "\"etag-v160\"")
    }

    @Test("UpdateService surfaces 403 rate limit error and dismissError resets to idle")
    @MainActor
    func updateServiceRateLimitAndDismiss() async throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let slug = "testowner/sonybar-403-\(UUID().uuidString.prefix(8))"
        MockURLProtocol.register(slug: slug) { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 403,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (response, Data())
        }
        defer { MockURLProtocol.unregister(slug: slug) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]

        let settings = AppSettings(defaults: defaults)
        let updater = UpdateService(
            settings: settings,
            currentVersionString: "1.5.4",
            repositorySlug: slug,
            apiSessionConfiguration: config
        )
        defer { updater.invalidate() }

        updater.checkForUpdates(userInitiated: true)
        for _ in 0..<40 {
            if case .error = updater.state { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .error(let message, _) = updater.state else {
            Issue.record("Expected .error state, got \(updater.state)")
            return
        }
        #expect(message.lowercased().contains("rate limit"))

        updater.dismissError()
        #expect(updater.state == .idle)
        #expect(updater.retryableRelease == nil)
    }

    @Test("UpdateService refuses install without Ed25519 signature even when inline digest and SHA256SUMS exist")
    @MainActor
    func updateServiceRefusesMissingSignatureDespiteInlineDigest() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let sampleHash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let assetURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.6.0/SonyBar-1.6.0-arm64.zip"))
        let checksumURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.6.0/SHA256SUMS.txt"))
        let htmlURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v1.6.0"))

        let asset = ReleaseAsset(
            name: "SonyBar-1.6.0-arm64.zip",
            downloadURL: assetURL,
            size: 1234,
            digestSHA256: sampleHash,
            kind: .appZip
        )
        let release = ReleaseInfo(
            version: SemanticVersion(major: 1, minor: 6, patch: 0),
            tagName: "v1.6.0",
            title: "SonyBar 1.6.0",
            releaseNotes: "Unsigned release test",
            htmlURL: htmlURL,
            preferredAsset: asset,
            checksumAssetURL: checksumURL,
            checksumSignatureAssetURL: nil
        )

        let settings = AppSettings(defaults: defaults)
        let updater = UpdateService(settings: settings, currentVersionString: "1.5.4")
        defer { updater.invalidate() }

        updater.downloadAndInstall(release)
        guard case .error(let message, _) = updater.state else {
            Issue.record("Expected .error when signature is missing, got \(updater.state)")
            return
        }
        #expect(message.lowercased().contains("ed25519"))
    }

    @Test("AppSettings migrates legacy hideIconWhenDisconnected and persists menuBarVisibility and hideDisconnectedDevices")
    @MainActor
    func appSettingsVisibilityMigration() {
        let (defaults1, suite1) = makeIsolatedDefaults()
        defer { defaults1.removePersistentDomain(forName: suite1) }

        defaults1.set(false, forKey: "sonybar.hideIconWhenDisconnected")
        let migrated = AppSettings(defaults: defaults1)
        #expect(migrated.menuBarVisibility == .always)
        #expect(migrated.hideIconWhenDisconnected == false)
        #expect(migrated.hideDisconnectedDevices == true)

        migrated.menuBarVisibility = .whenActiveAudioOutput
        migrated.hideDisconnectedDevices = false

        let reloaded = AppSettings(defaults: defaults1)
        #expect(reloaded.menuBarVisibility == .whenActiveAudioOutput)
        #expect(reloaded.hideIconWhenDisconnected == true)
        #expect(reloaded.hideDisconnectedDevices == false)

        let (defaults2, suite2) = makeIsolatedDefaults()
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let fresh = AppSettings(defaults: defaults2)
        #expect(fresh.menuBarVisibility == .whenConnected)
    }

    @Test("StatusBarPopoverController.makePresentation respects whenActiveAudioOutput visibility")
    @MainActor
    func statusItemActiveAudioOutputVisibility() {
        var device = SonyDevice(id: "11:22:33:44:55:66", name: "WH-1000XM6", formFactor: .overEar, isConnected: true)
        device.battery.singleLevel = 96

        let hiddenWhenNotOutput = StatusBarPopoverController.makePresentation(
            devices: [device],
            selectedDeviceID: device.id,
            style: .iconAndBattery,
            visibility: .whenActiveAudioOutput,
            isAnyConnectedDeviceActiveAudioOutput: false,
            forceRevealMenuBar: false
        )
        #expect(hiddenWhenNotOutput.isVisible == false)

        let visibleWhenOutput = StatusBarPopoverController.makePresentation(
            devices: [device],
            selectedDeviceID: device.id,
            style: .iconAndBattery,
            visibility: .whenActiveAudioOutput,
            isAnyConnectedDeviceActiveAudioOutput: true,
            forceRevealMenuBar: false
        )
        #expect(visibleWhenOutput.isVisible == true)

        let revealedOnReopen = StatusBarPopoverController.makePresentation(
            devices: [device],
            selectedDeviceID: device.id,
            style: .iconAndBattery,
            visibility: .whenActiveAudioOutput,
            isAnyConnectedDeviceActiveAudioOutput: false,
            forceRevealMenuBar: true
        )
        #expect(revealedOnReopen.isVisible == true)
    }

    @Test("DeviceHeaderView.resolveEarbudPills shows only active or reporting earbud pills")
    @MainActor
    func resolveEarbudPillsBehavior() {
        var pixelLeftOnly = BatteryState()
        pixelLeftOnly.leftLevel = 88
        pixelLeftOnly.rightLevel = 92
        let p1 = DeviceHeaderView.resolveEarbudPills(
            battery: pixelLeftOnly,
            isPixelBuds: true,
            leftBudActive: true,
            rightBudActive: false
        )
        #expect(p1 == VisibleEarbudPills(showLeft: true, showRight: false, showCase: false, showSyncingFallback: false))

        var pixelBothWithCase = BatteryState()
        pixelBothWithCase.leftLevel = 75
        pixelBothWithCase.rightLevel = 78
        pixelBothWithCase.caseLevel = 80
        let p2 = DeviceHeaderView.resolveEarbudPills(
            battery: pixelBothWithCase,
            isPixelBuds: true,
            leftBudActive: true,
            rightBudActive: true
        )
        #expect(p2 == VisibleEarbudPills(showLeft: true, showRight: true, showCase: true, showSyncingFallback: false))

        var sonyRightOnly = BatteryState()
        sonyRightOnly.rightLevel = 64
        let p3 = DeviceHeaderView.resolveEarbudPills(
            battery: sonyRightOnly,
            isPixelBuds: false,
            leftBudActive: nil,
            rightBudActive: nil
        )
        #expect(p3 == VisibleEarbudPills(showLeft: false, showRight: true, showCase: false, showSyncingFallback: false))

        let empty = BatteryState()
        let p4 = DeviceHeaderView.resolveEarbudPills(
            battery: empty,
            isPixelBuds: false,
            leftBudActive: nil,
            rightBudActive: nil
        )
        #expect(p4 == VisibleEarbudPills(showLeft: false, showRight: false, showCase: false, showSyncingFallback: true))
    }
}
