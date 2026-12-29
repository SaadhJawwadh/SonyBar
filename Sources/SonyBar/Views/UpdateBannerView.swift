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

/// Compact inline OTA update status card rendered in both the main popover and Updates settings tab.
public struct UpdateBannerView: View {
    @ObservedObject var updater: UpdateService

    @State private var showReleaseNotes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(updater: UpdateService) {
        self.updater = updater
    }

    public var body: some View {
        Group {
            switch updater.state {
            case .available(let release):
                availableCard(for: release)
            case .downloading(let release, let progress, let received, let total):
                downloadingCard(for: release, progress: progress, bytesReceived: received, totalBytes: total)
            case .verifying(let release):
                progressStatusCard(
                    title: "Verifying v\(release.version.description)…",
                    subtitle: "Verifying SHA-256 checksum for v\(release.version.description)…"
                )
            case .installing(let release):
                progressStatusCard(
                    title: "Installing v\(release.version.description)…",
                    subtitle: "Installing v\(release.version.description) & relaunching…"
                )
            case .readyToOpenInstaller(let release, let url):
                readyToInstallCard(for: release, installerURL: url)
            case .error(let message, let fallbackURL):
                errorCard(message: message, fallbackURL: fallbackURL)
            case .idle, .checking, .upToDate:
                EmptyView()
            }
        }
        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: updater.state)
        .onChange(of: updater.availableRelease?.version) { _, _ in
            showReleaseNotes = false
        }
    }

    @ViewBuilder
    private func availableCard(for release: ReleaseInfo) -> some View {
        let trimmedNotes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)

        SonyBarCard(padding: 11, cornerRadius: SonyBarTheme.cardCornerRadius) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)

                    Text("Update Available")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)

                    Text("v\(release.version.description)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())

                    if release.isPrerelease {
                        Text("Beta")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    Button {
                        updater.openReleasePage(release.htmlURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
                    .help("Open release page on GitHub")
                    .accessibilityLabel("Open release page on GitHub")
                }

                if !trimmedNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            if reduceMotion {
                                showReleaseNotes.toggle()
                            } else {
                                withAnimation(SonyBarTheme.snappySpring) {
                                    showReleaseNotes.toggle()
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showReleaseNotes ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 10)
                                Text("Release Notes")
                                    .font(.system(size: 10.5, weight: .medium))
                                Spacer()
                                if let size = release.preferredAsset?.size, size > 0 {
                                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                                        .font(.system(size: 10))
                                        .monospacedDigit()
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityExpanded(showReleaseNotes)

                        if showReleaseNotes {
                            ScrollView(.vertical, showsIndicators: true) {
                                Text(trimmedNotes)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 76)
                            .padding(7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.045))
                            )
                        }
                    }
                } else if let size = release.preferredAsset?.size, size > 0 {
                    Text("Download size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    if release.preferredAsset != nil {
                        Button {
                            updater.downloadAndInstall(release)
                        } label: {
                            Text("Update Now")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button {
                            updater.openReleasePage(release.htmlURL)
                        } label: {
                            Text("View Release")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Button("Skip") {
                        updater.skipVersion(release.version)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func downloadingCard(
        for release: ReleaseInfo,
        progress: Double,
        bytesReceived: Int64,
        totalBytes: Int64
    ) -> some View {
        let clampedProgress = min(1.0, max(0.0, progress))
        let receivedText = ByteCountFormatter.string(fromByteCount: max(0, bytesReceived), countStyle: .file)
        let totalText = totalBytes > 0 ? ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file) : nil

        return SonyBarCard(padding: 11, cornerRadius: SonyBarTheme.cardCornerRadius) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)

                    Text("Downloading v\(release.version.description)…")
                        .font(.system(size: 12, weight: .semibold))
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
        }
    }

    private func progressStatusCard(title: String, subtitle: String) -> some View {
        SonyBarCard(padding: 11, cornerRadius: SonyBarTheme.cardCornerRadius) {
            HStack(spacing: 9) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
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

    private func readyToInstallCard(for release: ReleaseInfo, installerURL: URL) -> some View {
        SonyBarCard(padding: 11, cornerRadius: SonyBarTheme.cardCornerRadius) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("v\(release.version.description) ready")
                        .font(.system(size: 12, weight: .semibold))
                    Text(installerURL.lastPathComponent)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Button("Open Installer") {
                    NSWorkspace.shared.open(installerURL)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func errorCard(message: String, fallbackURL: URL?) -> some View {
        SonyBarCard(padding: 11, cornerRadius: SonyBarTheme.cardCornerRadius) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    Button("Retry") {
                        if let retryRelease = updater.availableRelease {
                            updater.downloadAndInstall(retryRelease)
                        } else {
                            updater.checkForUpdates(userInitiated: true)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(updater.state.isUpdateOperationInFlight)

                    Button("GitHub") {
                        updater.openReleasePage(fallbackURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func accessibilityExpanded(_ isExpanded: Bool) -> some View {
        self.accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}
