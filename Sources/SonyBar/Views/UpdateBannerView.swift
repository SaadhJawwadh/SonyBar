import SwiftUI
import AppKit

extension UpdateState {
    var shouldShowBanner: Bool {
        switch self {
        case .idle, .checking, .upToDate:
            return false
        case .available, .downloading, .verifying, .installing, .readyToOpenInstaller, .error:
            return true
        }
    }

    var isUpdateOperationInFlight: Bool {
        switch self {
        case .checking, .downloading, .verifying, .installing:
            return true
        case .idle, .upToDate, .available, .readyToOpenInstaller, .error:
            return false
        }
    }
}

/// Soft-tinted OTA update banner styled to match SonyBar v1.4 cards inside the menu bar popover.
public struct UpdateBannerView: View {
    public enum Style: Sendable {
        case compact
        case detailed
    }

    @ObservedObject var updater: UpdateService
    private let style: Style

    @State private var showReleaseNotes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(updater: UpdateService, style: Style = .compact) {
        self.updater = updater
        self.style = style
    }

    public var body: some View {
        Group {
            switch updater.state {
            case .available(let release):
                availableView(for: release)
            case .downloading(let release, let progress, let received, let total):
                downloadingView(for: release, progress: progress, bytesReceived: received, totalBytes: total)
            case .verifying(let release):
                progressStatusView(
                    title: "Verifying v\(release.version.description)…",
                    subtitle: "Verifying Ed25519 signature & SHA-256…"
                )
            case .installing(let release):
                progressStatusView(
                    title: "Installing v\(release.version.description)…",
                    subtitle: "Relaunching SonyBar automatically…"
                )
            case .readyToOpenInstaller(let release, let url):
                readyToInstallView(for: release, installerURL: url)
            case .error(let message, let fallbackURL):
                errorView(message: message, fallbackURL: fallbackURL)
            case .idle, .checking, .upToDate:
                EmptyView()
            }
        }
        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: updater.state)
        .onChange(of: updater.availableRelease?.version) { _, _ in
            showReleaseNotes = false
        }
    }

    // MARK: - Available

    @ViewBuilder
    private func availableView(for release: ReleaseInfo) -> some View {
        let trimmedNotes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)

        if style == .compact {
            bannerCard(tint: .accentColor, padding: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text("SonyBar v\(release.version.description)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            if release.isPrerelease {
                                Text("Beta")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 0.5)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                        }
                        Text("Update available")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    Button("Skip") {
                        updater.skipVersion(release.version)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                    if release.preferredAsset != nil {
                        Button("Update") {
                            SonyBarHaptics.tap()
                            updater.downloadAndInstall(release)
                        }
                        .sonyBarGlassButton(prominent: true)
                        .controlSize(.mini)
                    } else {
                        Button("View") {
                            SonyBarHaptics.tap()
                            updater.openReleasePage(release.htmlURL)
                        }
                        .sonyBarGlassButton(prominent: true)
                        .controlSize(.mini)
                    }
                }
            }
        } else {
            bannerCard(tint: .accentColor, padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text("SonyBar v\(release.version.description)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                if release.isPrerelease {
                                    Text("Beta")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.14), in: Capsule())
                                }
                            }
                            if let size = release.preferredAsset?.size, size > 0 {
                                Text("Download size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 4)
                    }

                    if !trimmedNotes.isEmpty {
                        DisclosureGroup("Release Notes", isExpanded: $showReleaseNotes) {
                            ScrollView(.vertical, showsIndicators: true) {
                                Text(trimmedNotes)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .padding(6)
                            }
                            .frame(maxHeight: 110)
                            .background(
                                .background.opacity(0.65),
                                in: RoundedRectangle(cornerRadius: SonyBarTheme.innerCornerRadius, style: .continuous)
                            )
                            .padding(.top, 4)
                        }
                        .font(.system(size: 11, weight: .medium))
                    }

                    HStack(spacing: 6) {
                        if release.preferredAsset != nil {
                            Button("Update Now") {
                                SonyBarHaptics.tap()
                                updater.downloadAndInstall(release)
                            }
                            .sonyBarGlassButton(prominent: true)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        } else {
                            Button("View Release") {
                                SonyBarHaptics.tap()
                                updater.openReleasePage(release.htmlURL)
                            }
                            .sonyBarGlassButton(prominent: true)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                        }

                        Button("Skip") {
                            SonyBarHaptics.tap()
                            updater.skipVersion(release.version)
                        }
                        .sonyBarGlassButton()
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Downloading

    private func downloadingView(
        for release: ReleaseInfo,
        progress: Double,
        bytesReceived: Int64,
        totalBytes: Int64
    ) -> some View {
        let clampedProgress = min(1.0, max(0.0, progress))
        let receivedText = ByteCountFormatter.string(fromByteCount: max(0, bytesReceived), countStyle: .file)
        let totalText = totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file) : nil

        return bannerCard(tint: .accentColor, padding: style == .compact ? 10 : 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Downloading v\(release.version.description)…")
                        .font(.system(size: style == .compact ? 11.5 : 12, weight: .semibold))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if totalBytes > 0 {
                        Text("\(Int((clampedProgress * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                ProgressView(value: clampedProgress)
                    .progressViewStyle(.linear)

                HStack(spacing: 8) {
                    Text(totalText.map { "\(receivedText) of \($0)" } ?? receivedText)
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button("Cancel") {
                        SonyBarHaptics.tap()
                        updater.cancelDownload()
                    }
                    .sonyBarGlassButton()
                    .controlSize(.mini)
                }
            }
        }
    }

    // MARK: - Verifying / Installing

    private func progressStatusView(title: String, subtitle: String) -> some View {
        bannerCard(tint: .accentColor, padding: style == .compact ? 10 : 12) {
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: style == .compact ? 11.5 : 12, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Ready to Open Installer

    private func readyToInstallView(for release: ReleaseInfo, installerURL: URL) -> some View {
        bannerCard(tint: .green, padding: style == .compact ? 10 : 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("v\(release.version.description) ready")
                        .font(.system(size: style == .compact ? 11.5 : 12, weight: .semibold))
                    Text(installerURL.lastPathComponent)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Button("Open") {
                    SonyBarHaptics.tap()
                    NSWorkspace.shared.open(installerURL)
                }
                .sonyBarGlassButton(prominent: true)
                .controlSize(style == .compact ? .mini : .small)
            }
        }
    }

    // MARK: - Error

    private func errorView(message: String, fallbackURL: URL?) -> some View {
        bannerCard(tint: .orange, padding: style == .compact ? 10 : 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    Button("Retry") {
                        SonyBarHaptics.tap()
                        updater.retryLastFailedAction()
                    }
                    .sonyBarGlassButton(prominent: true)
                    .controlSize(.mini)
                    .disabled(updater.state.isUpdateOperationInFlight)

                    Button("GitHub") {
                        SonyBarHaptics.tap()
                        updater.openReleasePage(fallbackURL)
                    }
                    .sonyBarGlassButton()
                    .controlSize(.mini)

                    Spacer(minLength: 4)

                    Button("Dismiss") {
                        updater.dismissError()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Tinted v1.4 Card Surface

    private func bannerCard<Content: View>(
        tint: Color,
        padding: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: SonyBarTheme.cardCornerRadius, style: .continuous)

        return content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.11), in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                tint.opacity(colorSchemeContrast == .increased ? 0.48 : 0.30),
                                tint.opacity(colorSchemeContrast == .increased ? 0.25 : 0.12)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
    }
}
