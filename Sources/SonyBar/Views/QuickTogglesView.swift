import SwiftUI
import AppKit

public struct QuickTogglesView: View {
    private let device: SonyDevice
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var systemAudio: SystemAudioService
    private let isCurrentAudioOutput: Bool
    private let onVolumeChange: (Int) -> Void
    private let onEQChange: (EQPreset) -> Void
    private let onSpeakToChatToggle: (Bool) -> Void
    private let onDSEEToggle: (Bool) -> Void
    private let onRingPixelBuds: (UInt8) -> Void
    private let onAnnounceNow: () -> Void

    @State private var volumeSlider: Double = 15
    @State private var isDraggingVolume = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        device: SonyDevice,
        settings: AppSettings,
        systemAudio: SystemAudioService,
        isCurrentAudioOutput: Bool = true,
        onVolumeChange: @escaping (Int) -> Void,
        onEQChange: @escaping (EQPreset) -> Void,
        onSpeakToChatToggle: @escaping (Bool) -> Void,
        onDSEEToggle: @escaping (Bool) -> Void,
        onRingPixelBuds: @escaping (UInt8) -> Void,
        onAnnounceNow: @escaping () -> Void
    ) {
        self.device = device
        self._settings = ObservedObject(wrappedValue: settings)
        self._systemAudio = ObservedObject(wrappedValue: systemAudio)
        self.isCurrentAudioOutput = isCurrentAudioOutput
        self.onVolumeChange = onVolumeChange
        self.onEQChange = onEQChange
        self.onSpeakToChatToggle = onSpeakToChatToggle
        self.onDSEEToggle = onDSEEToggle
        self.onRingPixelBuds = onRingPixelBuds
        self.onAnnounceNow = onAnnounceNow
    }

    public var body: some View {
        SonyBarCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(device.isPixelBuds ? "Pixel Buds Controls" : "Audio & Smart Features")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)

                if device.isPixelBuds {
                    pixelBudsControls
                } else {
                    sonyControls
                }

                Divider()

                AlignedToggleRow(
                    "Announce on Connect",
                    systemImage: "megaphone",
                    isOn: $settings.speakOnConnect
                )

                Button {
                    SonyBarHaptics.tap()
                    onAnnounceNow()
                } label: {
                    Label("Announce Status Now", systemImage: "speaker.wave.3.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .sonyBarGlassButton()
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .onAppear {
            volumeSlider = Double(max(0, min(30, device.volume)))
            systemAudio.refresh()
        }
        .onChange(of: device.volume) { _, newValue in
            if !isDraggingVolume {
                volumeSlider = Double(max(0, min(30, newValue)))
            }
        }
    }

    // MARK: - Sony Controls

    @ViewBuilder
    private var sonyControls: some View {
        let caps = device.capabilities
        let hasToggles = caps.supportsSpeakToChat || caps.supportsDSEE

        if caps.supportsHeadphoneVolume {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    HStack(spacing: 7) {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.primary)
                            .frame(width: 16, alignment: .center)
                            .accessibilityHidden(true)
                        Text("Headphone Volume")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if !device.hasVolumeReading {
                        Text("Syncing")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    Text("\(Int(volumeSlider.rounded())) / 30")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(device.hasVolumeReading ? Color.secondary : Color.secondary.opacity(0.7))
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: Int(volumeSlider.rounded()))
                }

                Slider(value: $volumeSlider, in: 0...30) { editing in
                    isDraggingVolume = editing
                    if !editing {
                        let snapped = Int(volumeSlider.rounded())
                        volumeSlider = Double(snapped)
                        onVolumeChange(snapped)
                    }
                }
                .onChange(of: Int(volumeSlider.rounded())) { _, _ in
                    if isDraggingVolume {
                        SonyBarHaptics.selection()
                    }
                }
                .accessibilityLabel("Headphone Volume")
                .accessibilityValue("\(Int(volumeSlider.rounded())) of 30")
            }
        }

        if caps.supportsEQ {
            if caps.supportsHeadphoneVolume {
                Divider()
            }
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.primary)
                        .frame(width: 16, alignment: .center)
                        .accessibilityHidden(true)
                    Text("Equalizer")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                Spacer()
                Picker(
                    "Equalizer",
                    selection: Binding(
                        get: { device.eqPreset },
                        set: { onEQChange($0) }
                    )
                ) {
                    ForEach(EQPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 145)
            }
        }

        if hasToggles {
            if caps.supportsHeadphoneVolume || caps.supportsEQ {
                Divider()
            }

            if caps.supportsSpeakToChat {
                AlignedToggleRow(
                    "Speak-to-Chat",
                    systemImage: "bubble.left.and.text.bubble.right",
                    isOn: Binding(
                        get: { device.speakToChatEnabled },
                        set: { onSpeakToChatToggle($0) }
                    )
                )
                .help("Preserves sensitivity and timeout configured in Sony Sound Connect")
            }

            if caps.supportsDSEE {
                AlignedToggleRow(
                    "DSEE Extreme",
                    systemImage: "sparkles",
                    isOn: Binding(
                        get: { device.dseeExtremeEnabled },
                        set: { onDSEEToggle($0) }
                    )
                )
            }
        }
    }

    // MARK: - Pixel Buds Controls

    private var pixelBudsControls: some View {
        let showAlternateOutput = !isCurrentAudioOutput && !systemAudio.currentOutputDeviceName.isEmpty

        return Group {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button {
                        SonyBarHaptics.tap()
                        systemAudio.setMuted(!systemAudio.isMuted)
                    } label: {
                        Image(systemName: systemAudio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(systemAudio.isMuted ? Color.red : Color.primary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .help(systemAudio.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(systemAudio.isMuted ? "Unmute output volume" : "Mute output volume")

                    Text(showAlternateOutput ? "Mac Output Volume" : "Output Volume")
                        .font(.system(size: 12))

                    Spacer()

                    Text(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(systemAudio.isMuted ? Color.red : Color.secondary)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: Int(systemAudio.outputVolume.rounded()))
                }

                if showAlternateOutput {
                    Text(systemAudio.currentOutputDeviceName)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Slider(
                    value: Binding(
                        get: { systemAudio.outputVolume },
                        set: { systemAudio.setVolume(percent: $0.rounded()) }
                    ),
                    in: 0...100
                )
                .accessibilityLabel(showAlternateOutput ? "Mac Output Volume" : "Output Volume")
                .accessibilityValue(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded())) percent")
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Label("Find My Pixel Buds", systemImage: "bell.badge.waveform")
                        .font(.system(size: 12))
                    Spacer()
                    if device.isRinging {
                        HStack(spacing: 4) {
                            StatusDot(color: .red, size: 6, isPulsing: true)
                            Text("Ringing")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                    }
                }

                HStack(spacing: 5) {
                    Button("Ring L") {
                        SonyBarHaptics.tap()
                        onRingPixelBuds(0x02)
                    }
                    .sonyBarGlassButton()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    Button("Ring R") {
                        SonyBarHaptics.tap()
                        onRingPixelBuds(0x01)
                    }
                    .sonyBarGlassButton()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    Button("Both") {
                        SonyBarHaptics.tap()
                        onRingPixelBuds(0x03)
                    }
                    .sonyBarGlassButton()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    Button("Stop") {
                        SonyBarHaptics.tap()
                        onRingPixelBuds(0x00)
                    }
                    .sonyBarGlassButton(prominent: true)
                    .tint(device.isRinging ? .red : .secondary)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                }
            }

            Button {
                SonyBarHaptics.tap()
                if let url = URL(string: "https://mypixelbuds.google.com") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open Pixel Buds Web Settings (EQ & Firmware)", systemImage: "safari")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .sonyBarGlassButton()
            .controlSize(.small)
        }
    }
}
