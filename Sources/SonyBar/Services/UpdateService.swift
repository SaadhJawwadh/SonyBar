import AppKit
import Combine
import CryptoKit
import Foundation

public struct ReleaseAsset: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case appZip
        case pkg
        case dmg
    }

    public let name: String
    public let downloadURL: URL
    public let size: Int64
    public let digestSHA256: String?
    public let kind: Kind

    public init(
        name: String,
        downloadURL: URL,
        size: Int64,
        digestSHA256: String? = nil,
        kind: Kind
    ) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
        self.digestSHA256 = digestSHA256
        self.kind = kind
    }
}

public struct ReleaseInfo: Equatable, Sendable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let htmlURL: URL
    public let isPrerelease: Bool
    public let preferredAsset: ReleaseAsset?
    public let checksumAssetURL: URL?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        releaseNotes: String,
        publishedAt: Date? = nil,
        htmlURL: URL,
        isPrerelease: Bool = false,
        preferredAsset: ReleaseAsset? = nil,
        checksumAssetURL: URL? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.isPrerelease = isPrerelease
        self.preferredAsset = preferredAsset
        self.checksumAssetURL = checksumAssetURL
    }
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(Date)
    case available(ReleaseInfo)
    case downloading(ReleaseInfo, progress: Double, bytesReceived: Int64, totalBytes: Int64)
    case verifying(ReleaseInfo)
    case installing(ReleaseInfo)
    case readyToOpenInstaller(ReleaseInfo, URL)
    case error(String, URL?)
}

private enum UpdateError: LocalizedError, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case untrustedURL(URL)
    case untrustedRedirect(URL)
    case checksumUnavailable(String)
    case checksumMismatch
    case archiveExtractionFailed(String)
    case appBundleNotFound
    case invalidBundleIdentifier(String?)
    case codeSignatureInvalid(String)
    case fileMoveFailed(String)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Received an invalid response from GitHub."
        case .httpStatus(let code):
            return "Server returned HTTP \(code)."
        case .untrustedURL(let url):
            return "Blocked untrusted download host: \(url.host ?? url.absoluteString)."
        case .untrustedRedirect(let url):
            return "Blocked redirect to untrusted host: \(url.host ?? url.absoluteString)."
        case .checksumUnavailable(let name):
            return "No SHA-256 checksum found for \(name). Automatic install aborted for security."
        case .checksumMismatch:
            return "SHA-256 checksum verification failed. The download was discarded."
        case .archiveExtractionFailed(let detail):
            return "Failed to extract update archive: \(detail)"
        case .appBundleNotFound:
            return "SonyBar.app was not found inside the downloaded archive."
        case .invalidBundleIdentifier(let identifier):
            return "Unexpected bundle identifier (\(identifier ?? "missing")) in downloaded app."
        case .codeSignatureInvalid(let detail):
            return "Code signature verification failed: \(detail)"
        case .fileMoveFailed(let detail):
            return "Could not move verified update file: \(detail)"
        case .launchFailed(let detail):
            return "Could not launch the update installer: \(detail)"
        }
    }
}

private struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let draft: Bool?
    let prerelease: Bool?
    let publishedAt: String?
    let htmlURL: String
    let assets: [GitHubAssetDTO]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case draft
        case prerelease
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case assets
    }
}

private struct GitHubAssetDTO: Decodable {
    let name: String
    let browserDownloadURL: String
    let size: Int64?
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
        case digest
    }
}

private let sonyBarBundleIdentifier = "com.sonybar.macos.app"
private let trustedDownloadHosts: Set<String> = [
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "api.github.com"
]

/// Strictly static swap script; all runtime values are passed via positional parameters $1-$4.
private let otaInstallScript = #"""
PID="$1"
SRC="$2"
DST="$3"
STAGING="$4"
BAK="${DST}.bak"

if [ -z "$PID" ] || [ ! -d "$SRC" ] || [ -z "$DST" ] || [ -z "$STAGING" ]; then
  exit 1
fi

i=0
while [ "$i" -lt 30 ]; do
  if ! /bin/kill -0 "$PID" 2>/dev/null; then
    break
  fi
  /bin/sleep 0.5
  i=$((i + 1))
done

if /bin/kill -0 "$PID" 2>/dev/null; then
  exit 1
fi

DST_DIR=$(/usr/bin/dirname "$DST")
/bin/mkdir -p "$DST_DIR"
/bin/rm -rf "$BAK"

HAD_OLD=0
if [ -e "$DST" ]; then
  /bin/mv "$DST" "$BAK" || exit 1
  HAD_OLD=1
fi

if ! /bin/mv "$SRC" "$DST" 2>/dev/null; then
  if ! /usr/bin/ditto "$SRC" "$DST" 2>/dev/null; then
    /bin/rm -rf "$DST"
    if [ "$HAD_OLD" -eq 1 ] && [ -e "$BAK" ]; then
      /bin/mv "$BAK" "$DST" 2>/dev/null || true
    fi
    exit 1
  fi
fi

/bin/rm -rf "$BAK"
/usr/bin/xattr -dr com.apple.quarantine "$DST" 2>/dev/null || true
/bin/rm -rf "$STAGING"
/usr/bin/open -n "$DST"
"""#

private final class TrustedRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, UpdateService.isTrustedDownloadURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var lastProgressTimestamp: TimeInterval = 0
    private var savedFileURL: URL?
    private var pendingError: Error?
    private var didFinish = false

    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onCompletion: @Sendable (Result<URL, Error>) -> Void

    init(
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onCompletion: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onCompletion = onCompletion
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url, UpdateService.isTrustedDownloadURL(url) else {
            if let badURL = request.url {
                recordError(UpdateError.untrustedRedirect(badURL))
            } else {
                recordError(UpdateError.invalidResponse)
            }
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldReport: Bool = lock.withLock {
            let isComplete = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
            if isComplete || (now - lastProgressTimestamp) >= 0.1 {
                lastProgressTimestamp = now
                return true
            }
            return false
        }

        if shouldReport {
            onProgress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse {
            if !(200...299).contains(http.statusCode) {
                recordError(UpdateError.httpStatus(http.statusCode))
                return
            }
            if let finalURL = http.url, !UpdateService.isTrustedDownloadURL(finalURL) {
                recordError(UpdateError.untrustedURL(finalURL))
                return
            }
        }

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonyBarDownload-\(UUID().uuidString).tmp")
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            lock.withLock {
                if pendingError == nil {
                    savedFileURL = destination
                } else {
                    try? FileManager.default.removeItem(at: destination)
                }
            }
        } catch {
            recordError(UpdateError.fileMoveFailed(error.localizedDescription))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let result: Result<URL, Error>? = lock.withLock {
            guard !didFinish else { return nil }
            didFinish = true

            if let pendingError {
                if let savedFileURL {
                    try? FileManager.default.removeItem(at: savedFileURL)
                    self.savedFileURL = nil
                }
                return .failure(pendingError)
            }

            if let error {
                if let savedFileURL {
                    try? FileManager.default.removeItem(at: savedFileURL)
                    self.savedFileURL = nil
                }
                return .failure(error)
            }

            if let savedFileURL {
                self.savedFileURL = nil
                return .success(savedFileURL)
            }

            return .failure(UpdateError.invalidResponse)
        }

        if let result {
            onCompletion(result)
        }
    }

    private func recordError(_ error: Error) {
        lock.withLock {
            if pendingError == nil {
                pendingError = error
            }
        }
    }
}

@MainActor
public final class UpdateService: ObservableObject {
    @Published public private(set) var state: UpdateState = .idle
    public let currentVersion: SemanticVersion
    public let repositorySlug: String

    private static let maxChecksumResponseBytes = 1_048_576
    private static let initialCheckDelaySeconds: UInt64 = 15
    private static let repeatingCheckIntervalSeconds: UInt64 = 21_600
    private static let minimumAutoCheckInterval: TimeInterval = 86_400

    private let settings: AppSettings
    private let diagnostics: DiagnosticsLogger?
    private let onUpdateFound: ((ReleaseInfo) -> Void)?
    private let apiSession: URLSession

    private var backgroundTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var activeDownloadSession: URLSession?
    private var activeDownloadDelegate: UpdateDownloadDelegate?
    private var activeDownloadRelease: ReleaseInfo?
    private var lastETagEndpoint: String?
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
        onUpdateFound: ((ReleaseInfo) -> Void)? = nil
    ) {
        self.settings = settings
        self.diagnostics = diagnostics
        let rawVersion = currentVersionString
            ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
            ?? "1.5.3"
        self.currentVersion = SemanticVersion(rawVersion) ?? SemanticVersion(major: 1, minor: 5, patch: 3)
        self.repositorySlug = repositorySlug
        self.onUpdateFound = onUpdateFound

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.apiSession = URLSession(configuration: configuration, delegate: TrustedRedirectDelegate(), delegateQueue: nil)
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

    public func checkForUpdates(userInitiated: Bool = true) {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }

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
           lastETagEndpoint == endpoint {
            request.setValue(settings.lastUpdateETag, forHTTPHeaderField: "If-None-Match")
        }

        let session = apiSession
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
                    self.lastETagEndpoint = endpoint
                } else {
                    self.settings.lastUpdateETag = ""
                    self.lastETagEndpoint = endpoint
                }

                let parsed = try Self.parseRelease(from: data, includePrereleases: includePrereleases)
                guard let release = parsed, release.version > self.currentVersion else {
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
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        guard Self.isTrustedDownloadURL(asset.downloadURL) else {
            let message = UpdateError.untrustedURL(asset.downloadURL).localizedDescription
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        let inlineDigest = Self.normalizeSHA256(asset.digestSHA256)
        if inlineDigest == nil {
            guard let checksumURL = release.checksumAssetURL else {
                let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
            guard Self.isTrustedDownloadURL(checksumURL) else {
                let message = UpdateError.untrustedURL(checksumURL).localizedDescription
                state = .error(message, release.htmlURL)
                diagnostics?.log(message, category: .updater, level: .error)
                return
            }
        }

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
                    session?.finishTasksAndInvalidate()

                    switch result {
                    case .failure(let error):
                        if let urlError = error as? URLError, urlError.code == .cancelled {
                            return
                        }
                        let message = Self.friendlyErrorMessage(for: error)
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

        if let releaseToRestore {
            state = .available(releaseToRestore)
        } else if case .downloading = state {
            state = .idle
        }
        diagnostics?.log("Update download cancelled.", category: .updater, level: .info)
    }

    public func skipVersion(_ version: SemanticVersion) {
        settings.skippedUpdateVersion = version.description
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

    // MARK: - Pure Testable Helpers

    nonisolated public static func parseRelease(from data: Data, includePrereleases: Bool) throws -> ReleaseInfo? {
        guard let firstByte = data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }) else {
            throw UpdateError.invalidResponse
        }

        let decoder = JSONDecoder()
        let dtos: [GitHubReleaseDTO]
        if firstByte == 0x7B { // '{'
            dtos = [try decoder.decode(GitHubReleaseDTO.self, from: data)]
        } else if firstByte == 0x5B { // '['
            dtos = try decoder.decode([GitHubReleaseDTO].self, from: data)
        } else {
            throw UpdateError.invalidResponse
        }

        var candidates: [ReleaseInfo] = []
        for dto in dtos {
            if dto.draft == true { continue }
            let isPrerelease = dto.prerelease == true
            if !includePrereleases && isPrerelease { continue }
            guard let version = SemanticVersion(dto.tagName) else { continue }
            guard let htmlURL = URL(string: dto.htmlURL),
                  htmlURL.scheme?.lowercased() == "https" else { continue }

            let rawAssets = dto.assets ?? []
            var installableAssets: [ReleaseAsset] = []
            for item in rawAssets {
                guard let url = URL(string: item.browserDownloadURL),
                      let kind = assetKind(for: item.name) else {
                    continue
                }
                let asset = ReleaseAsset(
                    name: item.name,
                    downloadURL: url,
                    size: max(0, item.size ?? 0),
                    digestSHA256: normalizeSHA256(item.digest),
                    kind: kind
                )
                installableAssets.append(asset)
            }

            let preferred = selectPreferredAsset(from: installableAssets)
            let checksumURL = selectChecksumAssetURL(from: rawAssets, preferredAssetName: preferred?.name)

            let titleText: String
            if let rawTitle = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
                titleText = rawTitle
            } else {
                titleText = dto.tagName
            }

            let release = ReleaseInfo(
                version: version,
                tagName: dto.tagName,
                title: titleText,
                releaseNotes: dto.body ?? "",
                publishedAt: parseISO8601Date(dto.publishedAt),
                htmlURL: htmlURL,
                isPrerelease: isPrerelease,
                preferredAsset: preferred,
                checksumAssetURL: checksumURL
            )
            candidates.append(release)
        }

        return candidates.max { $0.version < $1.version }
    }

    nonisolated public static func selectPreferredAsset(from assets: [ReleaseAsset]) -> ReleaseAsset? {
        guard !assets.isEmpty else { return nil }

        func kindRank(_ kind: ReleaseAsset.Kind) -> Int {
            switch kind {
            case .appZip: return 0
            case .pkg: return 1
            case .dmg: return 2
            }
        }

        func archRank(_ name: String) -> Int {
            let lower = name.lowercased()
            if lower.contains("arm64") || lower.contains("aarch64") || lower.contains("apple-silicon") {
                return 0
            }
            if lower.contains("x86_64") || lower.contains("amd64") || lower.contains("intel") {
                return 2
            }
            return 1
        }

        return assets.enumerated().min { lhs, rhs in
            let lKind = kindRank(lhs.element.kind)
            let rKind = kindRank(rhs.element.kind)
            if lKind != rKind { return lKind < rKind }

            let lArch = archRank(lhs.element.name)
            let rArch = archRank(rhs.element.name)
            if lArch != rArch { return lArch < rArch }

            return lhs.offset < rhs.offset
        }?.element
    }

    nonisolated public static func parseSHA256Sums(_ text: String, matchingFilename filename: String) -> String? {
        let normalizedTarget = stripLeadingDotSlash(filename.trimmingCharacters(in: .whitespacesAndNewlines))
        let targetBase = (normalizedTarget as NSString).lastPathComponent
        guard !targetBase.isEmpty else { return nil }

        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var fallbackBasenameMatch: String?

        for line in lines {
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true) { char in
                char == " " || char == "\t"
            }
            guard parts.count == 2 else { continue }
            let hashCandidate = String(parts[0])
            guard isValidSHA256Hex(hashCandidate) else { continue }

            var pathToken = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if pathToken.hasPrefix("*") {
                pathToken.removeFirst()
                pathToken = pathToken.trimmingCharacters(in: .whitespaces)
            }
            let normalizedCandidate = stripLeadingDotSlash(pathToken)

            if normalizedCandidate == normalizedTarget {
                return hashCandidate.lowercased()
            }
            if fallbackBasenameMatch == nil,
               (normalizedCandidate as NSString).lastPathComponent == targetBase {
                fallbackBasenameMatch = hashCandidate.lowercased()
            }
        }

        if let fallbackBasenameMatch {
            return fallbackBasenameMatch
        }

        // Support standalone single-hash .sha256 files containing only the 64-char hex digest.
        if lines.count == 1, isValidSHA256Hex(lines[0]) {
            return lines[0].lowercased()
        }

        return nil
    }

    nonisolated public static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return false
        }
        guard url.user == nil && url.password == nil else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        return trustedDownloadHosts.contains(host)
    }

    // MARK: - Private Helpers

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
        if let inlineDigest = Self.normalizeSHA256(asset.digestSHA256) {
            expectedHash = inlineDigest
        } else if let checksumURL = release.checksumAssetURL {
            do {
                expectedHash = try await fetchExpectedSHA256(from: checksumURL, matchingFilename: asset.name)
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to fetch checksum: \(message)", category: .updater, level: .error)
                return
            }
        } else {
            let message = UpdateError.checksumUnavailable(asset.name).localizedDescription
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
            state = .error(message, release.htmlURL)
            diagnostics?.log(message, category: .updater, level: .error)
            return
        }

        guard actualHash.lowercased() == expectedHash.lowercased() else {
            let message = UpdateError.checksumMismatch.localizedDescription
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
                state = .readyToOpenInstaller(release, destination)
                diagnostics?.log("Verified installer ready at \(destination.lastPathComponent).", category: .updater, level: .info)
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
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

            let stagedApp: URL
            do {
                stagedApp = try await Task.detached(priority: .userInitiated) {
                    try UpdateService.extractAndVerifyAppBundle(from: downloadedFile, into: stagingDir)
                }.value
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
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
                state = .readyToOpenInstaller(release, stagedApp)
                diagnostics?.log("Install directory not writable; revealed staged SonyBar.app in Finder.", category: .updater, level: .warning)
                return
            }

            let isHeadlessOrTesting = (NSClassFromString("XCTestCase") != nil)
            if isHeadlessOrTesting || Bundle.main.bundleURL.pathExtension != "app" {
                shouldCleanupStaging = false
                state = .readyToOpenInstaller(release, stagedApp)
                diagnostics?.log("Staged verified SonyBar.app at \(stagedApp.path).", category: .updater, level: .info)
                return
            }

            do {
                try Self.spawnSwapAndRelaunch(stagedApp: stagedApp, targetApp: targetApp, stagingDir: stagingDir)
                shouldCleanupStaging = false
                diagnostics?.log("Installing update v\(release.version) and relaunching SonyBar.", category: .updater, level: .info)
                if let app: NSApplication = NSApp, app.isRunning {
                    app.terminate(nil)
                }
            } catch {
                let message = Self.friendlyErrorMessage(for: error)
                state = .error(message, release.htmlURL)
                diagnostics?.log("Failed to launch updater script: \(message)", category: .updater, level: .error)
            }
        }
    }

    private func fetchExpectedSHA256(from url: URL, matchingFilename filename: String) async throws -> String {
        guard Self.isTrustedDownloadURL(url) else {
            throw UpdateError.untrustedURL(url)
        }

        var request = URLRequest(url: url)
        request.setValue("text/plain, application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("SonyBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await apiSession.data(for: request)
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
        guard data.count <= Self.maxChecksumResponseBytes,
              let text = String(data: data, encoding: .utf8),
              let hash = Self.parseSHA256Sums(text, matchingFilename: filename) else {
            throw UpdateError.checksumUnavailable(filename)
        }
        return hash
    }

    nonisolated private static func assetKind(for filename: String) -> ReleaseAsset.Kind? {
        let lower = filename.lowercased()
        if lower.hasSuffix(".sha256")
            || lower.hasSuffix(".sha256sum")
            || lower.hasSuffix(".txt")
            || lower.hasSuffix(".sig")
            || lower.hasSuffix(".asc")
            || lower.hasSuffix(".json") {
            return nil
        }
        if lower.hasSuffix(".zip") { return .appZip }
        if lower.hasSuffix(".pkg") { return .pkg }
        if lower.hasSuffix(".dmg") { return .dmg }
        return nil
    }

    nonisolated private static func selectChecksumAssetURL(
        from assets: [GitHubAssetDTO],
        preferredAssetName: String?
    ) -> URL? {
        let exactAssetChecksumName = preferredAssetName.map { "\($0.lowercased()).sha256" }
        var ranked: [(rank: Int, url: URL)] = []

        for asset in assets {
            guard let url = URL(string: asset.browserDownloadURL),
                  url.scheme?.lowercased() == "https" else {
                continue
            }
            let lower = asset.name.lowercased()
            if let exactAssetChecksumName, lower == exactAssetChecksumName {
                ranked.append((0, url))
            } else if lower == "sha256sums.txt" || lower == "sha256sums" {
                ranked.append((1, url))
            } else if lower == "checksums.txt" || lower == "checksums" {
                ranked.append((2, url))
            } else if lower.hasSuffix(".sha256") || lower.hasSuffix(".sha256sum") || lower.hasSuffix(".sha256.txt") {
                ranked.append((3, url))
            }
        }

        return ranked.min { $0.rank < $1.rank }?.url
    }

    nonisolated private static func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let hasMore: Bool = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty else {
                    return false
                }
                hasher.update(data: chunk)
                return true
            }
            if !hasMore { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func moveVerifiedInstaller(from tempURL: URL, filename: String) throws -> URL {
        let fm = FileManager.default
        let rawBase = (filename as NSString).lastPathComponent
        let safeBase = (rawBase.isEmpty || rawBase == "." || rawBase == "..") ? "SonyBar-Update.dmg" : rawBase

        let baseDir: URL
        if let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
           fm.isWritableFile(atPath: downloads.path) {
            baseDir = downloads
        } else {
            let fallbackDir = fm.temporaryDirectory.appendingPathComponent("SonyBarUpdate-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: fallbackDir, withIntermediateDirectories: true)
            baseDir = fallbackDir
        }

        var destination = baseDir.appendingPathComponent(safeBase)
        if fm.fileExists(atPath: destination.path) {
            let ext = (safeBase as NSString).pathExtension
            let stem = (safeBase as NSString).deletingPathExtension
            let suffix = String(UUID().uuidString.prefix(8))
            let uniqueName = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            destination = baseDir.appendingPathComponent(uniqueName)
        }

        do {
            try fm.moveItem(at: tempURL, to: destination)
        } catch {
            try fm.copyItem(at: tempURL, to: destination)
            try? fm.removeItem(at: tempURL)
        }
        return destination
    }

    nonisolated private static func extractAndVerifyAppBundle(from zipURL: URL, into stagingDir: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let extractResult = try runProcess(
            executablePath: "/usr/bin/ditto",
            arguments: ["-xk", zipURL.path, stagingDir.path]
        )
        guard extractResult.exitCode == 0 else {
            throw UpdateError.archiveExtractionFailed(extractResult.stderr.isEmpty ? "exit code \(extractResult.exitCode)" : extractResult.stderr)
        }

        guard let stagedApp = findAppBundle(in: stagingDir) else {
            throw UpdateError.appBundleNotFound
        }

        let executableURL = stagedApp.appendingPathComponent("Contents/MacOS/SonyBar")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: executableURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw UpdateError.appBundleNotFound
        }

        let infoPlistURL = stagedApp.appendingPathComponent("Contents/Info.plist")
        let plistData = try Data(contentsOf: infoPlistURL)
        let plistObject = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        let dict = plistObject as? [String: Any]
        let bundleID = dict?["CFBundleIdentifier"] as? String
        guard bundleID == sonyBarBundleIdentifier else {
            throw UpdateError.invalidBundleIdentifier(bundleID)
        }

        let signResult = try runProcess(
            executablePath: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", stagedApp.path]
        )
        guard signResult.exitCode == 0 else {
            throw UpdateError.codeSignatureInvalid(signResult.stderr.isEmpty ? "exit code \(signResult.exitCode)" : signResult.stderr)
        }

        return stagedApp
    }

    nonisolated private static func findAppBundle(in stagingDir: URL) -> URL? {
        let fm = FileManager.default
        let direct = stagingDir.appendingPathComponent("SonyBar.app", isDirectory: true)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: direct.path, isDirectory: &isDir), isDir.boolValue {
            return direct
        }

        guard let children = try? fm.contentsOfDirectory(
            at: stagingDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for child in children {
            if child.lastPathComponent == "__MACOSX" { continue }
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            let nested = child.appendingPathComponent("SonyBar.app", isDirectory: true)
            var nestedIsDir: ObjCBool = false
            if fm.fileExists(atPath: nested.path, isDirectory: &nestedIsDir), nestedIsDir.boolValue {
                return nested
            }
        }
        return nil
    }

    nonisolated private static func spawnSwapAndRelaunch(stagedApp: URL, targetApp: URL, stagingDir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            otaInstallScript,
            "--",
            String(ProcessInfo.processInfo.processIdentifier),
            stagedApp.path,
            targetApp.path,
            stagingDir.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw UpdateError.launchFailed(error.localizedDescription)
        }
    }

    nonisolated private static func runProcess(
        executablePath: String,
        arguments: [String]
    ) throws -> (exitCode: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stderrPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        try process.run()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stderrText = String(data: stderrData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, stderrText)
    }

    nonisolated private static func normalizeSHA256(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("sha256:") {
            value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        guard isValidSHA256Hex(value) else { return nil }
        return value.lowercased()
    }

    nonisolated private static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57)   // 0-9
                || (v >= 65 && v <= 70)   // A-F
                || (v >= 97 && v <= 102)  // a-f
        }
    }

    nonisolated private static func stripLeadingDotSlash(_ path: String) -> String {
        var result = path
        while result.hasPrefix("./") {
            result.removeFirst(2)
        }
        return result
    }

    nonisolated private static func parseISO8601Date(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    nonisolated private static func isValidRepositorySlug(_ slug: String) -> Bool {
        let parts = slug.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                return (v >= 48 && v <= 57)
                    || (v >= 65 && v <= 90)
                    || (v >= 97 && v <= 122)
                    || v == 45 || v == 46 || v == 95
            }
        }
    }

    nonisolated private static func rateLimitMessage(from response: HTTPURLResponse) -> String {
        if let resetRaw = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let resetTimestamp = TimeInterval(resetRaw) {
            let seconds = max(0, resetTimestamp - Date().timeIntervalSince1970)
            let minutes = max(1, Int(ceil(seconds / 60.0)))
            return "GitHub API rate limit reached. Try again in about \(minutes) min."
        }
        return "GitHub API rate limit reached. Please try again later."
    }

    nonisolated private static func friendlyErrorMessage(for error: Error) -> String {
        if let updateError = error as? UpdateError {
            return updateError.localizedDescription
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "You appear to be offline. Check your connection and try again."
            case .timedOut:
                return "The request to GitHub timed out. Please try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "Could not reach GitHub. Check your network connection."
            default:
                return urlError.localizedDescription
            }
        }
        if error is DecodingError {
            return "Could not parse GitHub release metadata."
        }
        return error.localizedDescription
    }
}
