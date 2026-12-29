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

/// Adaptive OTA update status view: `.compact` renders a minimal tinted strip inside the menu bar popover,
/// while `.detailed` integrates seamlessly into Settings → Updates without nested card chrome.
public struct UpdateBannerView: View {
    public enum Style: Sendable {
        case compact
        case detailed
    }

    @ObservedObject var updater: UpdateService
    private let style: Style

    @State private var showReleaseNotes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    subtitle: "Checking SHA-256 checksum…"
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
            stripContainer(tint: .accentColor) {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text("v\(release.version.description)")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            if release.isPrerelease {
                                Text("Beta")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.orange)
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
                            updater.downloadAndInstall(release)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    } else {
                        Button("View") {
                            updater.openReleasePage(release.htmlURL)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("SonyBar v\(release.version.description)")
                                .font(.system(size: 13, weight: .semibold))
                            if release.isPrerelease {
                                Text("Beta")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                        }
                        if let size = release.preferredAsset?.size, size > 0 {
                            Text("Download size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Button("Skip") {
                        updater.skipVersion(release.version)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if release.preferredAsset != nil {
                        Button("Update Now") {
                            updater.downloadAndInstall(release)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("View Release") {
                            updater.openReleasePage(release.htmlURL)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                if !trimmedNotes.isEmpty {
                    DisclosureGroup("Release Notes", isExpanded: $showReleaseNotes) {
                        ScrollView(.vertical, showsIndicators: true) {
                            Text(trimmedNotes)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(6)
                        }
                        .frame(maxHeight: 110)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                        .padding(.top, 4)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Downloading

    @ViewBuilder
    private func downloadingView(
        for release: ReleaseInfo,
        progress: Double,
        bytesReceived: Int64,
        totalBytes: Int64
    ) -> some View {
        let clampedProgress = min(1.0, max(0.0, progress))
        let receivedText = ByteCountFormatter.string(fromByteCount: max(0, bytesReceived), countStyle: .file)
        let totalText = totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file) : nil

        let content = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Downloading v\(release.version.description)…")
                    .font(.system(size: style == .compact ? 11.5 : 12.5, weight: .semibold))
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
                    updater.cancelDownload()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }

        if style == .compact {
            stripContainer(tint: .accentColor) { content }
        } else {
            content.padding(.vertical, 2)
        }
    }

    // MARK: - Verifying / Installing

    @ViewBuilder
    private func progressStatusView(title: String, subtitle: String) -> some View {
        let content = HStack(spacing: 9) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: style == .compact ? 11.5 : 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }

        if style == .compact {
            stripContainer(tint: .accentColor) { content }
        } else {
            content.padding(.vertical, 2)
        }
    }

    // MARK: - Ready to Open Installer

    @ViewBuilder
    private func readyToInstallView(for release: ReleaseInfo, installerURL: URL) -> some View {
        let content = HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.green)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("v\(release.version.description) ready")
                    .font(.system(size: style == .compact ? 11.5 : 12.5, weight: .semibold))
                Text(installerURL.lastPathComponent)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Button("Open") {
                NSWorkspace.shared.open(installerURL)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(style == .compact ? .mini : .small)
        }

        if style == .compact {
            stripContainer(tint: .green) { content }
        } else {
            content.padding(.vertical, 2)
        }
    }

    // MARK: - Error

    @ViewBuilder
    private func errorView(message: String, fallbackURL: URL?) -> some View {
        let content = VStack(alignment: .leading, spacing: 6) {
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
                    if let retryRelease = updater.availableRelease {
                        updater.downloadAndInstall(retryRelease)
                    } else {
                        updater.checkForUpdates(userInitiated: true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(updater.state.isUpdateOperationInFlight)

                Button("GitHub") {
                    updater.openReleasePage(fallbackURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer(minLength: 0)
            }
        }

        if style == .compact {
            stripContainer(tint: .orange) { content }
        } else {
            content.padding(.vertical, 2)
        }
    }

    // MARK: - Compact Strip Surface

    private func stripContainer<Content: View>(
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.10))
            )
    }
}
