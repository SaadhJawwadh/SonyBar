import CryptoKit
import Foundation
import Testing
@testable import SonyBar

@Suite("SemanticVersion & UpdateService Tests")
struct UpdateServiceTests {
    private static let sampleHash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    @Test("Parses valid SemanticVersion strings and rejects invalid inputs")
    func semanticVersionParsing() {
        #expect(SemanticVersion("1.5.0") == SemanticVersion(major: 1, minor: 5, patch: 0))
        #expect(SemanticVersion("v1.4.1") == SemanticVersion(major: 1, minor: 4, patch: 1))
        #expect(SemanticVersion("V2.0") == SemanticVersion(major: 2, minor: 0, patch: 0))
        #expect(SemanticVersion("1.5.0-beta.1") == SemanticVersion(major: 1, minor: 5, patch: 0, prerelease: "beta.1"))

        let withBuild = SemanticVersion("1.5.0+build.9")
        #expect(withBuild == SemanticVersion(major: 1, minor: 5, patch: 0))
        #expect(withBuild?.prerelease == nil)
        #expect(withBuild?.description == "1.5.0")

        #expect(SemanticVersion("") == nil)
        #expect(SemanticVersion("abc") == nil)
        #expect(SemanticVersion("-1.0.0") == nil)
        #expect(SemanticVersion("1.2.3.4") == nil)
        #expect(SemanticVersion("1.5.0-") == nil)
    }

    @Test("Orders SemanticVersion values per SemVer 2.0.0 precedence")
    func semanticVersionOrdering() throws {
        let v141 = try #require(SemanticVersion("1.4.1"))
        let v150Alpha1 = try #require(SemanticVersion("1.5.0-alpha.1"))
        let v150Beta1 = try #require(SemanticVersion("1.5.0-beta.1"))
        let v150Beta2 = try #require(SemanticVersion("1.5.0-beta.2"))
        let v150Beta10 = try #require(SemanticVersion("1.5.0-beta.10"))
        let v150 = try #require(SemanticVersion("1.5.0"))
        let v150Build = try #require(SemanticVersion("1.5.0+build.42"))

        #expect(v141 < v150)
        #expect(v150Alpha1 < v150Beta1)
        #expect(v150Beta1 < v150Beta2)
        #expect(v150Beta2 < v150Beta10)
        #expect(v150Beta10 < v150)
        #expect(v150 == v150Build)
    }

    @Test("Parses single GitHub release JSON including sha256 digest and checksum asset")
    func parseSingleReleaseWithDigest() throws {
        let upperHash = Self.sampleHash.uppercased()
        let json = """
        {
          "tag_name": "v1.5.0",
          "name": "SonyBar 1.5.0",
          "body": "Hardened RFCOMM and OTA updates.",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-28T12:00:00Z",
          "html_url": "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v1.5.0",
          "assets": [
            {
              "name": "SonyBar-1.5.0-arm64.zip",
              "browser_download_url": "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0-arm64.zip",
              "size": 1234567,
              "digest": "sha256:\(upperHash)"
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SHA256SUMS.txt",
              "size": 92
            },
            {
              "name": "SHA256SUMS.txt.sig",
              "browser_download_url": "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SHA256SUMS.txt.sig",
              "size": 89
            }
          ]
        }
        """

        let release = try UpdateService.parseRelease(from: Data(json.utf8), includePrereleases: false)
        let unwrapped = try #require(release)
        #expect(unwrapped.version == SemanticVersion(major: 1, minor: 5, patch: 0))
        #expect(unwrapped.tagName == "v1.5.0")
        #expect(unwrapped.title == "SonyBar 1.5.0")
        #expect(unwrapped.isPrerelease == false)
        #expect(unwrapped.preferredAsset?.name == "SonyBar-1.5.0-arm64.zip")
        #expect(unwrapped.preferredAsset?.kind == .appZip)
        #expect(unwrapped.preferredAsset?.digestSHA256 == Self.sampleHash)
        #expect(unwrapped.checksumAssetURL?.lastPathComponent == "SHA256SUMS.txt")
        #expect(unwrapped.checksumSignatureAssetURL?.lastPathComponent == "SHA256SUMS.txt.sig")
    }

    @Test("Filters drafts and prereleases when parsing GitHub release arrays")
    func parseReleaseArrayFiltersProperly() throws {
        let json = """
        [
          {
            "tag_name": "v2.0.0",
            "draft": true,
            "prerelease": false,
            "html_url": "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v2.0.0",
            "assets": []
          },
          {
            "tag_name": "v1.6.0-beta.1",
            "draft": false,
            "prerelease": true,
            "html_url": "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v1.6.0-beta.1",
            "assets": []
          },
          {
            "tag_name": "v1.4.1",
            "draft": false,
            "prerelease": false,
            "html_url": "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v1.4.1",
            "assets": []
          },
          {
            "tag_name": "v1.5.0",
            "draft": false,
            "prerelease": false,
            "html_url": "https://github.com/SaadhJawwadh/SonyBar/releases/tag/v1.5.0",
            "assets": []
          }
        ]
        """

        let stableOnly = try UpdateService.parseRelease(from: Data(json.utf8), includePrereleases: false)
        #expect(stableOnly?.version == SemanticVersion(major: 1, minor: 5, patch: 0))

        let withPrerelease = try UpdateService.parseRelease(from: Data(json.utf8), includePrereleases: true)
        #expect(withPrerelease?.version == SemanticVersion(major: 1, minor: 6, patch: 0, prerelease: "beta.1"))
        #expect(withPrerelease?.isPrerelease == true)
    }

    @Test("Selects preferred release asset ordering appZip arm64 > pkg > dmg")
    func selectPreferredAssetOrdering() throws {
        let dmgURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0.dmg"))
        let pkgURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0.pkg"))
        let zipIntelURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0-x86_64.zip"))
        let zipArmURL = try #require(URL(string: "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0-arm64.zip"))

        let dmg = ReleaseAsset(name: "SonyBar-1.5.0.dmg", downloadURL: dmgURL, size: 10, kind: .dmg)
        let pkg = ReleaseAsset(name: "SonyBar-1.5.0.pkg", downloadURL: pkgURL, size: 10, kind: .pkg)
        let zipIntel = ReleaseAsset(name: "SonyBar-1.5.0-x86_64.zip", downloadURL: zipIntelURL, size: 10, kind: .appZip)
        let zipArm = ReleaseAsset(name: "SonyBar-1.5.0-arm64.zip", downloadURL: zipArmURL, size: 10, kind: .appZip)

        #expect(UpdateService.selectPreferredAsset(from: [dmg, pkg, zipIntel, zipArm]) == zipArm)
        #expect(UpdateService.selectPreferredAsset(from: [dmg, pkg]) == pkg)
        #expect(UpdateService.selectPreferredAsset(from: [dmg]) == dmg)
        #expect(UpdateService.selectPreferredAsset(from: []) == nil)
    }

    @Test("Parses SHA256SUMS formats and rejects malformed or missing entries")
    func parseSHA256SumsFormats() {
        let filename = "SonyBar-1.5.0-arm64.zip"
        let upperHash = Self.sampleHash.uppercased()

        let standard = "\(Self.sampleHash)  \(filename)\n"
        #expect(UpdateService.parseSHA256Sums(standard, matchingFilename: filename) == Self.sampleHash)

        let binaryMode = "\(Self.sampleHash) *\(filename)\n"
        #expect(UpdateService.parseSHA256Sums(binaryMode, matchingFilename: filename) == Self.sampleHash)

        let dotSlash = "\(upperHash)  ./\(filename)\n"
        #expect(UpdateService.parseSHA256Sums(dotSlash, matchingFilename: filename) == Self.sampleHash)

        let standalone = "\(upperHash)\n"
        #expect(UpdateService.parseSHA256Sums(standalone, matchingFilename: filename) == Self.sampleHash)

        let shortHash = String(Self.sampleHash.dropLast())
        #expect(UpdateService.parseSHA256Sums("\(shortHash)  \(filename)", matchingFilename: filename) == nil)

        let nonHexHash = String(repeating: "g", count: 64)
        #expect(UpdateService.parseSHA256Sums("\(nonHexHash)  \(filename)", matchingFilename: filename) == nil)

        #expect(UpdateService.parseSHA256Sums("\(Self.sampleHash)  OtherFile.zip", matchingFilename: filename) == nil)
    }

    @Test("Validates trusted GitHub HTTPS download URLs strictly")
    func trustedDownloadURLs() throws {
        let allowed = [
            "https://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0-arm64.zip",
            "https://objects.githubusercontent.com/github-production-release-asset/123",
            "https://release-assets.githubusercontent.com/github-production-release-asset/123",
            "https://api.github.com/repos/SaadhJawwadh/SonyBar/releases/latest"
        ]
        for raw in allowed {
            let url = try #require(URL(string: raw))
            #expect(UpdateService.isTrustedDownloadURL(url))
        }

        let rejected = [
            "http://github.com/SaadhJawwadh/SonyBar/releases/download/v1.5.0/SonyBar-1.5.0-arm64.zip",
            "https://evil.example.com/SonyBar-1.5.0-arm64.zip",
            "https://github.com.evil.com/SonyBar-1.5.0-arm64.zip",
            "file:///tmp/SonyBar-1.5.0-arm64.zip",
            "https://user:pass@github.com/SaadhJawwadh/SonyBar/releases/latest",
            "https://github.com:8443/SaadhJawwadh/SonyBar/releases/latest"
        ]
        for raw in rejected {
            let url = try #require(URL(string: raw))
            #expect(!UpdateService.isTrustedDownloadURL(url))
        }
    }

    @Test("Verifies Ed25519 signatures and rejects tampered payloads, wrong keys, and malformed signatures")
    func ed25519SignatureVerification() throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let wrongPublicKeyBase64 = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()

        let payload = Data("\(Self.sampleHash)  SonyBar-1.6.0-arm64.zip\n".utf8)
        let rawSignature = try privateKey.signature(for: payload)
        let base64Sig = Data(rawSignature.base64EncodedString().utf8)
        let base64SigWithNewline = Data((rawSignature.base64EncodedString() + "\n").utf8)

        #expect(UpdateService.verifyEd25519Signature(signatureData: base64Sig, for: payload, publicKeyBase64: publicKeyBase64))
        #expect(UpdateService.verifyEd25519Signature(signatureData: base64SigWithNewline, for: payload, publicKeyBase64: publicKeyBase64))
        #expect(UpdateService.verifyEd25519Signature(signatureData: rawSignature, for: payload, publicKeyBase64: publicKeyBase64))

        let tamperedPayload = Data("\(Self.sampleHash)  SonyBar-1.6.1-arm64.zip\n".utf8)
        #expect(!UpdateService.verifyEd25519Signature(signatureData: base64Sig, for: tamperedPayload, publicKeyBase64: publicKeyBase64))
        #expect(!UpdateService.verifyEd25519Signature(signatureData: base64Sig, for: payload, publicKeyBase64: wrongPublicKeyBase64))
        #expect(!UpdateService.verifyEd25519Signature(signatureData: Data("not-a-valid-sig".utf8), for: payload, publicKeyBase64: publicKeyBase64))
        #expect(!UpdateService.verifyEd25519Signature(signatureData: rawSignature.dropLast(), for: payload, publicKeyBase64: publicKeyBase64))
    }

    @Test("Pinned OTA Ed25519 public key decodes to a valid 32-byte Curve25519 key")
    func pinnedOTAPublicKeyIsValid() throws {
        let keyBytes = try #require(Data(base64Encoded: UpdateService.pinnedOTAPublicKeyBase64))
        #expect(keyBytes.count == 32)
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
    }
}
