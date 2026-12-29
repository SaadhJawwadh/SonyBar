import SwiftUI
import AppKit

public struct QuickTogglesView: View {
    private let device: SonyDevice
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var systemAudio: SystemAudioService
    private let onVolumeChange: (Int) -> Void
    private let onEQChange: (EQPreset) -> Void
    private let onSpeakToChatToggle: (Bool) -> Void
    private let onDSEEToggle: (Bool) -> Void
    private let onRingPixelBuds: (UInt8) -> Void
    private let onAnnounceNow: () -> Void

    @State private var volumeSlider: Double = 15
    @State private var isDraggingVolume = false

    public init(
        device: SonyDevice,
        settings: AppSettings,
        systemAudio: SystemAudioService,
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

                Toggle(isOn: $settings.speakOnConnect) {
                    Label("Announce on Connect", systemImage: "megaphone")
                        .font(.system(size: 12))
                }

                Button(action: onAnnounceNow) {
                    Label("Announce Status Now", systemImage: "speaker.wave.3.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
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

    private var sonyControls: some View {
        Group {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("Headphone Volume", systemImage: "speaker.wave.2")
                        .font(.system(size: 12))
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
                }

                Slider(value: $volumeSlider, in: 0...30, step: 1) { editing in
                    isDraggingVolume = editing
                    if !editing {
                        onVolumeChange(Int(volumeSlider.rounded()))
                    }
                }
                .accessibilityLabel("Headphone Volume")
                .accessibilityValue("\(Int(volumeSlider.rounded())) of 30")
            }

            if device.modelFamily != .wh1000xm6 {
                Divider()
                HStack {
                    Label("Equalizer", systemImage: "slider.vertical.3")
                        .font(.system(size: 12))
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

            Divider()

            Toggle(
                isOn: Binding(
                    get: { device.speakToChatEnabled },
                    set: { onSpeakToChatToggle($0) }
                )
            ) {
                Label("Speak-to-Chat", systemImage: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 12))
            }
            .help("Preserves sensitivity and timeout configured in Sony Sound Connect")

            Toggle(
                isOn: Binding(
                    get: { device.dseeExtremeEnabled },
                    set: { onDSEEToggle($0) }
                )
            ) {
                Label("DSEE Extreme", systemImage: "sparkles")
                    .font(.system(size: 12))
            }
        }
    }

    // MARK: - Pixel Buds Controls

    private var pixelBudsControls: some View {
        Group {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button {
                        systemAudio.setMuted(!systemAudio.isMuted)
                    } label: {
                        Image(systemName: systemAudio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(systemAudio.isMuted ? Color.red : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(systemAudio.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(systemAudio.isMuted ? "Unmute output volume" : "Mute output volume")

                    Text("Output Volume")
                        .font(.system(size: 12))

                    Spacer()

                    Text(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(systemAudio.isMuted ? Color.red : Color.secondary)
                }

                Slider(
                    value: Binding(
                        get: { systemAudio.outputVolume },
                        set: { systemAudio.setVolume(percent: $0) }
                    ),
                    in: 0...100,
                    step: 1
                )
                .accessibilityLabel("Output Volume")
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
                    Button("Ring L") { onRingPixelBuds(0x02) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    Button("Ring R") { onRingPixelBuds(0x01) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    Button("Both") { onRingPixelBuds(0x03) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    Button("Stop") { onRingPixelBuds(0x00) }
                        .buttonStyle(.borderedProminent)
                        .tint(device.isRinging ? .red : .secondary)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
            }

            Button {
                if let url = URL(string: "https://mypixelbuds.google.com") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open Pixel Buds Web Settings (EQ & Firmware)", systemImage: "safari")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
