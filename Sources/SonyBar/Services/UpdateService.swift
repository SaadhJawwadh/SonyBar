import AppKit
import Combine
import Foundation

@MainActor
public final class UpdateService: ObservableObject {
    @Published public private(set) var state: UpdateState = .idle
    @Published public private(set) var retryableRelease: ReleaseInfo?
    public let currentVersion: SemanticVersion
    public let repositorySlug: String
    public let pinnedPublicKeyBase64: String

    static let maxChecksumResponseBytes = 1_048_576
    static let maxSignatureResponseBytes = 4_096
    private static let initialCheckDelaySeconds: UInt64 = 15
    private static let repeatingCheckIntervalSeconds: UInt64 = 21_600
    private static let minimumAutoCheckInterval: TimeInterval = 86_400

    private final class SessionStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var apiSession: URLSession?
        private var downloadSession: URLSession?

        init(apiSession: URLSession) {
            self.apiSession = apiSession
        }

        func currentAPISession() -> URLSession? {
            lock.lock()
            defer { lock.unlock() }
            return apiSession
        }

        func setDownloadSession(_ session: URLSession?) {
            lock.lock()
            downloadSession = session
            lock.unlock()
        }

        func invalidateAll() {
            lock.lock()
            let api = apiSession
            apiSession = nil
            let dl = downloadSession
            downloadSession = nil
            lock.unlock()

            api?.invalidateAndCancel()
            dl?.invalidateAndCancel()
        }
    }

    private let settings: AppSettings
    private let diagnostics: DiagnosticsLogger?
    private let onUpdateFound: ((ReleaseInfo) -> Void)?
    private let sessionStorage: SessionStorage

    private var backgroundTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var activeDownloadSession: URLSession?
    private var activeDownloadDelegate: UpdateDownloadDelegate?
    private var activeDownloadRelease: ReleaseInfo?
    private var lastNotifiedVersion: SemanticVersion?

    public var availableRelease: ReleaseInfo? {
        switch state {
        case .available(let release),
             .downloading(let release, _, _, _),
             .verifying(let release),
             .installing(let release),
             .readyToOpenInstaller(let release, _):
            return release
        case .idle, .checking, .upToDate, .error:
            return nil
        }
    }

    public var hasAvailableUpdate: Bool {
        availableRelease != nil
    }

    public init(
        settings: AppSettings,
        diagnostics: DiagnosticsLogger? = nil,
        currentVersionString: String? = nil,
        repositorySlug: String = "SaadhJawwadh/SonyBar",
        pinnedPublicKeyBase64: String? = nil,
        apiSessionConfiguration: URLSessionConfiguration? = nil,
        onUpdateFound: ((ReleaseInfo) -> Void)? = nil
    ) {
        self.settings = settings
        self.diagnostics = diagnostics
        let rawVersion = currentVersionString
            ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
            ?? "1.5.5"
        self.currentVersion = SemanticVersion(rawVersion) ?? SemanticVersion(major: 1, minor: 5, patch: 5)
        self.repositorySlug = repositorySlug
        self.pinnedPublicKeyBase64 = (pinnedPublicKeyBase64 ?? Self.pinnedOTAPublicKeyBase64)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.onUpdateFound = onUpdateFound

        let configuration = apiSessionConfiguration ?? URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: TrustedRedirectDelegate(), delegateQueue: nil)
        self.sessionStorage = SessionStorage(apiSession: session)
    }

    deinit {
        sessionStorage.invalidateAll()
    }

    public func invalidate() {
        stopBackgroundChecks()
        sessionStorage.invalidateAll()
    }

    public func startBackgroundChecks() {
        backgroundTask?.cancel()
        backgroundTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.initialCheckDelaySeconds))
            guard !Task.isCancelled, let self else { return }
            self.runScheduledCheckIfDue()

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.repeatingCheckIntervalSeconds))
                guard !Task.isCancelled else { return }
                self.runScheduledCheckIfDue()
            }
        }
    }

    public func stopBackgroundChecks() {
        backgroundTask?.cancel()
        backgroundTask = nil
        checkTask?.cancel()
        checkTask = nil
        cancelDownload()
    }

    public func dismissError() {
        guard case .error = state else { return }
        retryableRelease = nil
        state = .idle
    }

    public func retryLastFailedAction() {
        if let release = retryableRelease {
            downloadAndInstall(release)
        } else {
            checkForUpdates(userInitiated: true)
        }
    }

    public func checkForUpdates(userInitiated: Bool = true) {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }

        guard let session = sessionStorage.currentAPISession() else { return }

        retryableRelease = nil
        let includePrereleases = settings.includePrereleaseUpdates
        let endpoint = includePrereleases
            ? "https://api.github.com/repos/\(repositorySlug)/releases?per_page=10"
            : "https://api.github.com/repos/\(repositorySlug)/releases/latest"
        let fallbackURL = URL(string: "https://github.com/\(repositorySlug)/releases")

        guard Self.isValidRepositorySlug(repositorySlug),
              let url = URL(string: endpoint),
              Self.isTrustedDownloadURL(url) else {
            let message = "Invalid GitHub repository configuration."
            state = .error(message, fallbackURL)
            diagnostics?.log("\(message) (\(repositorySlug))", category: .updater, level: .error)
            return
        }

        if userInitiated || !hasAvailableUpdate {
            state = .checking
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("SonyBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        if !userInitiated,
           !settings.lastUpdateETag.isEmpty,
           settings.lastUpdateETagEndpoint == endpoint {
            request.setValue(settings.lastUpdateETag, forHTTPHeaderField: "If-None-Match")
        }

        checkTask?.cancel()
        checkTask = Task { [weak self] in
            defer {
                if !Task.isCancelled, let self {
                    self.checkTask = nil
                }
            }

            do {
                let (data, response) = try await session.data(for: request)
                guard !Task.isCancelled, let self else { return }
                guard let http = response as? HTTPURLResponse else {
                    if userInitiated || !self.hasAvailableUpdate {
                        self.state = .error(UpdateError.invalidResponse.localizedDescription, fallbackURL)
                    }
                    self.diagnostics?.log("Update check received non-HTTP response.", category: .updater, level: .error)
                    return
                }

                if let finalURL = http.url, !Self.isTrustedDownloadURL(finalURL) {
                    if userInitiated || !self.hasAvailableUpdate {
                        self.state = .error(UpdateError.untrustedURL(finalURL).localizedDescription, fallbackURL)
                    }
                    self.diagnostics?.log("Update check blocked untrusted host: \(finalURL.host ?? "unknown")", category: .updater, level: .error)
                    return
                }

                let now = Date()

                if http.statusCode == 304 {
                    self.settings.lastUpdateCheckDate = now
                    if !self.hasAvailableUpdate {
                        self.state = .upToDate(now)
                    }
                    self.diagnostics?.log("Update check returned 304 Not Modified.", category: .updater, level: .info)
                    return
                }

                if http.statusCode == 403 || http.statusCode == 429 {
                    let message = Self.rateLimitMessage(from: http)
                    if userInitiated || !self.hasAvailableUpdate {
                        self.state = .error(message, fallbackURL)
                    }
                    self.diagnostics?.log(message, category: .updater, level: .warning)
                    return
                }

                if http.statusCode == 404 && !includePrereleases {
                    self.settings.lastUpdateCheckDate = now
                    if userInitiated {
                        self.state = .error("No published releases found yet.", fallbackURL)
                    } else if !self.hasAvailableUpdate {
                        self.state = .upToDate(now)
                    }
                    self.diagnostics?.log("GitHub returned 404 for latest release.", category: .updater, level: .warning)
                    return
                }

                if (300...399).contains(http.statusCode) {
                    let message = "Blocked redirect from GitHub update endpoint."
                    if userInitiated || !self.hasAvailableUpdate {
                        self.state = .error(message, fallbackURL)
                    }
                    self.diagnostics?.log(message, category: .updater, level: .error)
                    return
                }

                guard (200...299).contains(http.statusCode) else {
                    let message = "GitHub returned HTTP \(http.statusCode)."
                    if userInitiated || !self.hasAvailableUpdate {
                        self.state = .error(message, fallbackURL)
                    }
                    self.diagnostics?.log("Update check failed: \(message)", category: .updater, level: .error)
                    return
                }

                self.settings.lastUpdateCheckDate = now
                if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                    self.settings.lastUpdateETag = etag
                    self.settings.lastUpdateETagEndpoint = endpoint
                } else {
                    self.settings.lastUpdateETag = ""
                    self.settings.lastUpdateETagEndpoint = endpoint
                }

                let parsed = try Self.parseRelease(from: data, includePrereleases: includePrereleases)
                guard let release = parsed, release.version > self.currentVersion else {
                    self.retryableRelease = nil
                    self.state = .upToDate(now)
                    self.diagnostics?.log("SonyBar \(self.currentVersion) is up to date.", category: .updater, level: .info)
                    return
                }

                if !userInitiated && self.settings.skippedUpdateVersion == release.version.description {
                    if !self.hasAvailableUpdate {
                        self.state = .upToDate(now)
                    }
                    self.diagnostics?.log("Skipping update v\(release.version) (skipped by user).", category: .updater, level: .info)
                    return
                }

                self.retryableRelease = nil
                self.state = .available(release)
                self.diagnostics?.log("Update available: v\(release.version) (\(release.tagName)).", category: .updater, level: .info)

                if self.lastNotifiedVersion != release.version {
                    self.lastNotifiedVersion = release.version
                    self.onUpdateFound?(release)
                }
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                let message = Self.friendlyErrorMessage(for: error)
                if userInitiated || !self.hasAvailableUpdate {
                    self.state = .error(message, fallbackURL)
                }
                self.diagnostics?.log("Update check error: \(message)", category: .updater, level: .error)
            }
        }
    }

    public func downloadAndInstall(_ release: ReleaseInfo) {
        switch state {
        case .downloading, .verifying, .installing:
            return
        default:
            break
        }

        guard let asset = release.preferredAsset else {
            let message = "No compatible macOS download found for v\(release.version)."
            retryableRelease = release
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        guard Self.isTrustedDownloadURL(asset.downloadURL) else {
            let message = UpdateError.untrustedURL(asset.downloadURL).localizedDescription
            retryableRelease = release
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        if !pinnedPublicKeyBase64.isEmpty {
            guard let checksumURL = release.checksumAssetURL else {
                let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
            guard Self.isTrustedDownloadURL(checksumURL) else {
                let message = UpdateError.untrustedURL(checksumURL).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
            guard let signatureURL = release.checksumSignatureAssetURL else {
                let message = UpdateError.signatureUnavailable(asset.name).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
            guard Self.isTrustedDownloadURL(signatureURL) else {
                let message = UpdateError.untrustedURL(signatureURL).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
        } else {
            let inlineDigest = Self.normalizeSHA256(asset.digestSHA256)
            if inlineDigest == nil {
                guard let checksumURL = release.checksumAssetURL else {
                    let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
                    retryableRelease = release
                    state = .error(message, release.htmlURL)
                    diagnostics?.log(message, category: .updater, level: .error)
                    return
                }
                guard Self.isTrustedDownloadURL(checksumURL) else {
                    let message = UpdateError.untrustedURL(checksumURL).localizedDescription
                    retryableRelease = release
                    state = .error(message, release.htmlURL)
                    diagnostics?.log(message, category: .updater, level: .error)
                    return
                }
            }
        }

        retryableRelease = nil
        activeDownloadRelease = release
        state = .downloading(release, progress: 0.0, bytesReceived: 0, totalBytes: asset.size)
        diagnostics?.log("Downloading \(asset.name) for v\(release.version).", category: .updater, level: .info)

        let expectedAssetSize = asset.size
        let delegate = UpdateDownloadDelegate(
            onProgress: { [weak self] bytesWritten, bytesExpected in
                Task { @MainActor [weak self] in
                    guard let self, self.activeDownloadTask != nil else { return }
                    let total = bytesExpected > 0 ? bytesExpected : expectedAssetSize
                    let progress: Double
                    if total > 0 {
                        progress = min(1.0, max(0.0, Double(bytesWritten) / Double(total)))
                    } else {
                        progress = 0.0
                    }
                    self.state = .downloading(release, progress: progress, bytesReceived: bytesWritten, totalBytes: total)
                }
            },
            onCompletion: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else {
                        if case .success(let fileURL) = result {
                            try? FileManager.default.removeItem(at: fileURL)
                        }
                        return
                    }

                    let session = self.activeDownloadSession
                    self.activeDownloadTask = nil
                    self.activeDownloadSession = nil
                    self.activeDownloadDelegate = nil
                    self.activeDownloadRelease = nil
                    self.sessionStorage.setDownloadSession(nil)
                    session?.finishTasksAndInvalidate()

                    switch result {
                    case .failure(let error):
                        if let urlError = error as? URLError, urlError.code == .cancelled {
                            return
                        }
                        let message = Self.friendlyErrorMessage(for: error)
                        self.retryableRelease = release
                        self.state = .error(message, release.htmlURL)
                        self.diagnostics?.log("Update download failed: \(message)", category: .updater, level: .error)
                    case .success(let fileURL):
                        await self.verifyAndInstall(release: release, asset: asset, downloadedFile: fileURL)
                    }
                }
            }
        )

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData

        let delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .utility

        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: delegateQueue)
        var request = URLRequest(url: asset.downloadURL)
        request.setValue("SonyBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let task = session.downloadTask(with: request)
        activeDownloadDelegate = delegate
        activeDownloadSession = session
        activeDownloadTask = task
        sessionStorage.setDownloadSession(session)
        task.resume()
    }

    public func cancelDownload() {
        guard activeDownloadTask != nil || activeDownloadSession != nil else { return }
        let releaseToRestore = activeDownloadRelease
        activeDownloadTask?.cancel()
        activeDownloadSession?.invalidateAndCancel()
        activeDownloadTask = nil
        activeDownloadSession = nil
        activeDownloadDelegate = nil
        activeDownloadRelease = nil
        sessionStorage.setDownloadSession(nil)

        if let releaseToRestore {
            state = .available(releaseToRestore)
        } else if case .downloading = state {
            state = .idle
        }
        diagnostics?.log("Update download cancelled.", category: .updater, level: .info)
    }

    public func skipVersion(_ version: SemanticVersion) {
        settings.skippedUpdateVersion = version.description
        if retryableRelease?.version == version {
            retryableRelease = nil
        }
        if let current = availableRelease, current.version == version {
            state = .idle
        }
        diagnostics?.log("Skipped update v\(version).", category: .updater, level: .info)
    }

    public func openReleasePage(_ url: URL? = nil) {
        let target = url ?? URL(string: "https://github.com/\(repositorySlug)/releases")
        guard let target, target.scheme?.lowercased() == "https" else { return }
        NSWorkspace.shared.open(target)
    }

    // MARK: - Private Lifecycle

    private func runScheduledCheckIfDue() {
        guard settings.autoCheckForUpdates else { return }
        if let lastCheck = settings.lastUpdateCheckDate,
           Date().timeIntervalSince(lastCheck) < Self.minimumAutoCheckInterval {
            return
        }
        checkForUpdates(userInitiated: false)
    }

    private func verifyAndInstall(release: ReleaseInfo, asset: ReleaseAsset, downloadedFile: URL) async {
        var shouldCleanupDownload = true
        defer {
            if shouldCleanupDownload {
                try? FileManager.default.removeItem(at: downloadedFile)
            }
        }

        state = .verifying(release)

        let expectedHash: String
        if !pinnedPublicKeyBase64.isEmpty {
            guard let checksumURL = release.checksumAssetURL else {
                let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
            guard let signatureURL = release.checksumSignatureAssetURL else {
                let message = UpdateError.signatureUnavailable(asset.name).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }

            let checksumData: Data
            let signatureData: Data
            do {
                checksumData = try await fetchTrustedData(from: checksumURL, maxBytes: Self.maxChecksumResponseBytes)
                signatureData = try await fetchTrustedData(from: signatureURL, maxBytes: Self.maxSignatureResponseBytes)
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to fetch signed checksum manifest: \(message)", category: .updater, level: .error)
                return
            }

            guard Self.verifyEd25519Signature(
                signatureData: signatureData,
                for: checksumData,
                publicKeyBase64: pinnedPublicKeyBase64
            ) else {
                let message = UpdateError.signatureInvalid.localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("Ed25519 signature verification failed for \(asset.name).", category: .updater, level: .error)
                return
            }

            guard let checksumText = String(data: checksumData, encoding: .utf8),
                  let parsedHash = Self.parseSHA256Sums(checksumText, matchingFilename: asset.name) else {
                let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }

            if let inlineDigest = Self.normalizeSHA256(asset.digestSHA256), inlineDigest != parsedHash {
                let message = UpdateError.checksumMismatch.localizedDescription
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("GitHub asset digest conflicted with signed SHA256SUMS.txt for \(asset.name).", category: .updater, level: .error)
                return
            }

            diagnostics?.log("Ed25519 signature verified for SHA256SUMS.txt.", category: .updater, level: .info)
            expectedHash = parsedHash
        } else if let inlineDigest = Self.normalizeSHA256(asset.digestSHA256) {
            expectedHash = inlineDigest
        } else if let checksumURL = release.checksumAssetURL {
            do {
                expectedHash = try await fetchExpectedSHA256(from: checksumURL, matchingFilename: asset.name)
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to fetch checksum: \(message)", category: .updater, level: .error)
                return
            }
        } else {
            let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
            retryableRelease = release
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        let actualHash: String
        do {
            actualHash = try await Task.detached(priority: .userInitiated) {
                try UpdateService.computeSHA256(of: downloadedFile)
            }.value
        } catch {
            let message = "Failed to compute SHA-256 checksum: \(error.localizedDescription)"
            retryableRelease = release
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        guard actualHash.lowercased() == expectedHash.lowercased() else {
            let message = UpdateError.checksumMismatch.localizedDescription
            retryableRelease = release
            state = .error(message, release.htmlURL)
            diagnostics?.log(
                "SHA-256 mismatch for \(asset.name): expected \(expectedHash.prefix(12))..., got \(actualHash.prefix(12))...",
                category: .updater,
                level: .error
            )
            return
        }

        diagnostics?.log("SHA-256 verified for \(asset.name).", category: .updater, level: .info)

        switch asset.kind {
        case .pkg, .dmg:
            do {
                let destination = try Self.moveVerifiedInstaller(from: downloadedFile, filename: asset.name)
                shouldCleanupDownload = false
                NSWorkspace.shared.open(destination)
                retryableRelease = nil
                state = .readyToOpenInstaller(release, destination)
                diagnostics?.log("Verified installer ready at \(destination.lastPathComponent).", category: .updater, level: .info)
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to prepare installer: \(message)", category: .updater, level: .error)
            }

        case .appZip:
            state = .installing(release)
            let stagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("SonyBarUpdate-\(UUID().uuidString)", isDirectory: true)
            var shouldCleanupStaging = true
            defer {
                if shouldCleanupStaging {
                    try? FileManager.default.removeItem(at: stagingDir)
                }
            }

            let expectedVersion = release.version
            let installedVersion = currentVersion
            let stagedApp: URL
            do {
                stagedApp = try await Task.detached(priority: .userInitiated) {
                    try UpdateService.extractAndVerifyAppBundle(
                        from: downloadedFile,
                        into: stagingDir,
                        expectedVersion: expectedVersion,
                        currentVersion: installedVersion
                    )
                }.value
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("App bundle verification failed: \(message)", category: .updater, level: .error)
                return
            }

            let targetApp: URL
            if Bundle.main.bundleURL.pathExtension == "app" {
                targetApp = Bundle.main.bundleURL
            } else {
                targetApp = URL(fileURLWithPath: "/Applications/SonyBar.app", isDirectory: true)
            }

            let targetParent = targetApp.deletingLastPathComponent()
            if !FileManager.default.isWritableFile(atPath: targetParent.path) {
                shouldCleanupStaging = false
                NSWorkspace.shared.activateFileViewerSelecting([stagedApp])
                retryableRelease = nil
                state = .readyToOpenInstaller(release, stagedApp)
                diagnostics?.log("Install directory not writable; revealed staged SonyBar.app in Finder.", category: .updater, level: .warning)
                return
            }

            let isHeadlessOrTesting = (NSClassFromString("XCTestCase") != nil)
                || (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil)
                || Bundle.main.bundleURL.pathExtension != "app"
            if isHeadlessOrTesting {
                shouldCleanupStaging = false
                retryableRelease = nil
                state = .readyToOpenInstaller(release, stagedApp)
                diagnostics?.log("Staged verified SonyBar.app at \(stagedApp.path).", category: .updater, level: .info)
                return
            }

            do {
                try Self.spawnSwapAndRelaunch(stagedApp: stagedApp, targetApp: targetApp, stagingDir: stagingDir)
                shouldCleanupStaging = false
                retryableRelease = nil
                diagnostics?.log("Installing update v\(release.version) and relaunching SonyBar.", category: .updater, level: .info)
                if let app: NSApplication = NSApp, app.isRunning {
                    app.terminate(nil)
                }
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                retryableRelease = release
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to launch updater script: \(message)", category: .updater, level: .error)
            }
        }
    }

    private func fetchTrustedData(from url: URL, maxBytes: Int) async throws -> Data {
        guard let session = sessionStorage.currentAPISession() else {
            throw UpdateError.invalidResponse
        }
        guard Self.isTrustedDownloadURL(url) else {
            throw UpdateError.untrustedURL(url)
        }

        var request = URLRequest(url: url)
        request.setValue("text/plain, application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("SonyBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        if let finalURL = http.url, !Self.isTrustedDownloadURL(finalURL) {
            throw UpdateError.untrustedURL(finalURL)
        }
        if (300...399).contains(http.statusCode) {
            throw UpdateError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode)
        }
        guard data.count <= maxBytes else {
            throw UpdateError.invalidResponse
        }
        return data
    }

    private func fetchExpectedSHA256(from url: URL, matchingFilename filename: String) async throws -> String {
        let data = try await fetchTrustedData(from: url, maxBytes: Self.maxChecksumResponseBytes)
        guard let text = String(data: data, encoding: .utf8),
              let hash = Self.parseSHA256Sums(text, matchingFilename: filename) else {
            throw UpdateError.checksumUnavailable(filename)
        }
        return hash
    }
}
