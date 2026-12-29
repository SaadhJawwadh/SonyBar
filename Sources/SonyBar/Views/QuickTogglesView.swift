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
        SonyBarCard(padding: 12, cornerRadius: SonyBarTheme.cardCornerRadius) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(device.isPixelBuds ? "Pixel Buds Controls" : "Audio & Smart Features")

                if device.isPixelBuds {
                    pixelBudsSection
                } else {
                    sonyAudioSection
                }

                Divider()
                    .opacity(0.6)

                Toggle(isOn: $settings.speakOnConnect) {
                    Label("Announce on Connect", systemImage: "megaphone")
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Button(action: onAnnounceNow) {
                    Label("Announce Status Now", systemImage: "speaker.wave.3.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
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

    // MARK: - Pixel Buds Controls

    private var pixelBudsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Button {
                        systemAudio.setMuted(!systemAudio.isMuted)
                    } label: {
                        Image(systemName: systemAudio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(systemAudio.isMuted ? Color.red : Color.primary)
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 22, cornerRadius: 5))
                    .accessibilityLabel(systemAudio.isMuted ? "Unmute output volume" : "Mute output volume")

                    Text("Output Volume")
                        .font(.system(size: 12))

                    Spacer(minLength: 4)

                    stepButton(
                        systemName: "minus",
                        accessibilityLabel: "Decrease output volume by 5 percent",
                        disabled: systemAudio.outputVolume <= 0
                    ) {
                        let next = max(0, systemAudio.outputVolume - 5)
                        systemAudio.setVolume(percent: next)
                    }

                    Text(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(systemAudio.isMuted ? Color.red : Color.secondary)
                        .frame(minWidth: 38, alignment: .trailing)

                    stepButton(
                        systemName: "plus",
                        accessibilityLabel: "Increase output volume by 5 percent",
                        disabled: systemAudio.outputVolume >= 100
                    ) {
                        let next = min(100, systemAudio.outputVolume + 5)
                        systemAudio.setVolume(percent: next)
                    }
                }

                Slider(
                    value: Binding(
                        get: { systemAudio.outputVolume },
                        set: { systemAudio.setVolume(percent: $0) }
                    ),
                    in: 0...100,
                    step: 1
                )
                .controlSize(.small)
                .accessibilityLabel("Output Volume")
                .accessibilityValue(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded())) percent")
            }

            Divider()
                .opacity(0.6)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Label("Find My Pixel Buds", systemImage: "bell.badge.waveform")
                        .font(.system(size: 12))
                    Spacer()
                    if device.isRinging {
                        HStack(spacing: 4) {
                            StatusDot(color: .red, size: 5.5, isPulsing: true)
                            Text("Ringing")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                    }
                }

                HStack(spacing: 5) {
                    Button {
                        onRingPixelBuds(0x02)
                    } label: {
                        Text("Ring L")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onRingPixelBuds(0x01)
                    } label: {
                        Text("Ring R")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onRingPixelBuds(0x03)
                    } label: {
                        Text("Both")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onRingPixelBuds(0x00)
                    } label: {
                        HStack(spacing: 4) {
                            if device.isRinging {
                                StatusDot(color: .white, size: 5, isPulsing: true)
                            }
                            Text("Stop")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(device.isRinging ? .red : .secondary)
                    .controlSize(.small)
                }
            }

            Button {
                if let url = URL(string: "https://mypixelbuds.google.com") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open Pixel Buds Web Settings", systemImage: "safari")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: - Sony Audio & Smart Features

    private var sonyAudioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Label("Headphone Volume", systemImage: "speaker.wave.2")
                        .font(.system(size: 12))

                    if !device.hasVolumeReading {
                        HStack(spacing: 3) {
                            StatusDot(color: .orange, size: 5, isPulsing: true)
                            Text("Syncing")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.10), in: Capsule())
                        .help("Waiting for headphone volume level")
                    }

                    Spacer(minLength: 4)

                    stepButton(
                        systemName: "minus",
                        accessibilityLabel: "Decrease headphone volume",
                        disabled: Int(volumeSlider.rounded()) <= 0
                    ) {
                        let next = max(0, Int(volumeSlider.rounded()) - 1)
                        volumeSlider = Double(next)
                        onVolumeChange(next)
                    }

                    Text("\(Int(volumeSlider.rounded())) / 30")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(device.hasVolumeReading ? Color.secondary : Color.secondary.opacity(0.75))
                        .frame(minWidth: 42, alignment: .trailing)

                    stepButton(
                        systemName: "plus",
                        accessibilityLabel: "Increase headphone volume",
                        disabled: Int(volumeSlider.rounded()) >= 30
                    ) {
                        let next = min(30, Int(volumeSlider.rounded()) + 1)
                        volumeSlider = Double(next)
                        onVolumeChange(next)
                    }
                }

                Slider(value: $volumeSlider, in: 0...30, step: 1) { editing in
                    isDraggingVolume = editing
                    if !editing {
                        onVolumeChange(Int(volumeSlider.rounded()))
                    }
                }
                .controlSize(.small)
                .accessibilityLabel("Headphone Volume")
                .accessibilityValue("\(Int(volumeSlider.rounded())) of 30")
            }

            if device.modelFamily != .wh1000xm6 {
                Divider()
                    .opacity(0.6)

                HStack {
                    Label("Equalizer", systemImage: "slider.vertical.3")
                        .font(.system(size: 12))
                    Spacer()
                    Picker(
                        "",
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
                    .controlSize(.small)
                    .frame(width: 145)
                }
            }

            Divider()
                .opacity(0.6)

            Toggle(
                isOn: Binding(
                    get: { device.speakToChatEnabled },
                    set: { onSpeakToChatToggle($0) }
                )
            ) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Label("Speak-to-Chat", systemImage: "bubble.left.and.text.bubble.right")
                        .font(.system(size: 12))
                    Text("Preserves phone sensitivity & timeout")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Toggle(
                isOn: Binding(
                    get: { device.dseeExtremeEnabled },
                    set: { onDSEEToggle($0) }
                )
            ) {
                Label("DSEE Extreme", systemImage: "sparkles")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: - Helpers

    private func stepButton(
        systemName: String,
        accessibilityLabel: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 9.5, weight: .bold))
        }
        .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
        .disabled(disabled)
        .accessibilityLabel(accessibilityLabel)
    }
}
