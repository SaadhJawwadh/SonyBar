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
    public let checksumSignatureAssetURL: URL?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        releaseNotes: String,
        publishedAt: Date? = nil,
        htmlURL: URL,
        isPrerelease: Bool = false,
        preferredAsset: ReleaseAsset? = nil,
        checksumAssetURL: URL? = nil,
        checksumSignatureAssetURL: URL? = nil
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
        self.checksumSignatureAssetURL = checksumSignatureAssetURL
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

enum UpdateError: LocalizedError, Sendable {
    case invalidResponse
    case httpStatus(Int)
    case untrustedURL(URL)
    case untrustedRedirect(URL)
    case checksumUnavailable(String)
    case checksumMismatch
    case signatureUnavailable(String)
    case signatureInvalid
    case archiveExtractionFailed(String)
    case appBundleNotFound
    case invalidBundleIdentifier(String?)
    case invalidBundleVersion(expected: String, actual: String?)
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
        case .signatureUnavailable(let name):
            return "No Ed25519 release signature found for \(name). Automatic install aborted for security."
        case .signatureInvalid:
            return "Ed25519 signature verification failed. The update was discarded."
        case .archiveExtractionFailed(let detail):
            return "Failed to extract update archive: \(detail)"
        case .appBundleNotFound:
            return "SonyBar.app was not found inside the downloaded archive."
        case .invalidBundleIdentifier(let identifier):
            return "Unexpected bundle identifier (\(identifier ?? "missing")) in downloaded app."
        case .invalidBundleVersion(let expected, let actual):
            return "Downloaded app version (\(actual ?? "missing")) did not match expected update v\(expected)."
        case .codeSignatureInvalid(let detail):
            return "Code signature verification failed: \(detail)"
        case .fileMoveFailed(let detail):
            return "Could not move verified update file: \(detail)"
        case .launchFailed(let detail):
            return "Could not launch the update installer: \(detail)"
        }
    }
}

struct GitHubReleaseDTO: Decodable {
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

struct GitHubAssetDTO: Decodable {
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

final class TrustedRedirectDelegate: NSObject, URLSessionTaskDelegate {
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

final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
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

// MARK: - Pure Verification & Parsing Helpers

extension UpdateService {
    nonisolated public static let pinnedOTAPublicKeyBase64 = "Zx3pIwkkw9ST8Q1gGTDxueoSgzH/kFN1QsF43h2MA4w="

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
            let checksumSignatureURL = selectChecksumSignatureAssetURL(from: rawAssets, checksumAssetURL: checksumURL)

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
                checksumAssetURL: checksumURL,
                checksumSignatureAssetURL: checksumSignatureURL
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

    /// Verifies a raw 64-byte or base64-encoded Ed25519 signature against `payloadData`.
    nonisolated public static func verifyEd25519Signature(
        signatureData: Data,
        for payloadData: Data,
        publicKeyBase64: String
    ) -> Bool {
        let trimmedKey = publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let keyBytes = Data(base64Encoded: trimmedKey),
              keyBytes.count == 32,
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes) else {
            return false
        }

        let sigBytes: Data
        if let text = String(data: signatureData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let decoded = Data(base64Encoded: text),
           decoded.count == 64 {
            sigBytes = decoded
        } else if signatureData.count == 64 {
            sigBytes = signatureData
        } else {
            return false
        }

        return publicKey.isValidSignature(sigBytes, for: payloadData)
    }

    /// Rejects staged bundles whose version does not match the expected release or would downgrade.
    nonisolated public static func validateStagedBundleVersion(
        rawVersion: String?,
        expectedVersion: SemanticVersion,
        currentVersion: SemanticVersion
    ) -> Bool {
        guard let rawVersion, let parsed = SemanticVersion(rawVersion) else {
            return false
        }
        return parsed == expectedVersion && parsed > currentVersion
    }

    nonisolated static func computeSHA256(of fileURL: URL) throws -> String {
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

    nonisolated static func moveVerifiedInstaller(from tempURL: URL, filename: String) throws -> URL {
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

    nonisolated static func extractAndVerifyAppBundle(
        from zipURL: URL,
        into stagingDir: URL,
        expectedVersion: SemanticVersion,
        currentVersion: SemanticVersion
    ) throws -> URL {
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

        let rawVersion = dict?["CFBundleShortVersionString"] as? String
        guard validateStagedBundleVersion(
            rawVersion: rawVersion,
            expectedVersion: expectedVersion,
            currentVersion: currentVersion
        ) else {
            throw UpdateError.invalidBundleVersion(
                expected: expectedVersion.description,
                actual: rawVersion
            )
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

    nonisolated static func spawnSwapAndRelaunch(stagedApp: URL, targetApp: URL, stagingDir: URL) throws {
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

    nonisolated static func normalizeSHA256(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("sha256:") {
            value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        guard isValidSHA256Hex(value) else { return nil }
        return value.lowercased()
    }

    nonisolated static func isValidRepositorySlug(_ slug: String) -> Bool {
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

    nonisolated static func rateLimitMessage(from response: HTTPURLResponse) -> String {
        if let resetRaw = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let resetTimestamp = TimeInterval(resetRaw) {
            let seconds = max(0, resetTimestamp - Date().timeIntervalSince1970)
            let minutes = max(1, Int(ceil(seconds / 60.0)))
            return "GitHub API rate limit reached. Try again in about \(minutes) min."
        }
        return "GitHub API rate limit reached. Please try again later."
    }

    nonisolated static func friendlyErrorMessage(for error: Error) -> String {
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

    nonisolated private static func selectChecksumSignatureAssetURL(
        from assets: [GitHubAssetDTO],
        checksumAssetURL: URL?
    ) -> URL? {
        let exactSignatureName = checksumAssetURL.map { "\($0.lastPathComponent.lowercased()).sig" }
        var ranked: [(rank: Int, url: URL)] = []

        for asset in assets {
            guard let url = URL(string: asset.browserDownloadURL),
                  url.scheme?.lowercased() == "https" else {
                continue
            }
            let lower = asset.name.lowercased()
            if let exactSignatureName, lower == exactSignatureName {
                ranked.append((0, url))
            } else if lower == "sha256sums.sig" {
                ranked.append((1, url))
            } else if lower == "checksums.txt.sig" {
                ranked.append((2, url))
            } else if lower.hasSuffix(".sig") {
                ranked.append((3, url))
            }
        }

        return ranked.min { $0.rank < $1.rank }?.url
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
}
