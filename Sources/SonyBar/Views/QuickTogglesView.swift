import SwiftUI
import AppKit

public struct QuickTogglesView: View {
    private let device: SonyDevice
    @ObservedObject private var systemAudio: SystemAudioService
    private let onVolumeChange: (Int) -> Void
    private let onEQChange: (EQPreset) -> Void
    private let onSpeakToChatToggle: (Bool) -> Void
    private let onDSEEToggle: (Bool) -> Void
    private let onRingPixelBuds: (UInt8) -> Void

    @State private var volumeSlider: Double = 15
    @State private var isDraggingVolume = false

    public init(
        device: SonyDevice,
        systemAudio: SystemAudioService,
        onVolumeChange: @escaping (Int) -> Void,
        onEQChange: @escaping (EQPreset) -> Void,
        onSpeakToChatToggle: @escaping (Bool) -> Void,
        onDSEEToggle: @escaping (Bool) -> Void,
        onRingPixelBuds: @escaping (UInt8) -> Void
    ) {
        self.device = device
        self._systemAudio = ObservedObject(wrappedValue: systemAudio)
        self.onVolumeChange = onVolumeChange
        self.onEQChange = onEQChange
        self.onSpeakToChatToggle = onSpeakToChatToggle
        self.onDSEEToggle = onDSEEToggle
        self.onRingPixelBuds = onRingPixelBuds
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            volumeSection
                .padding(.horizontal, SonyBarTheme.horizontalPadding)

            ControlCenterDivider()

            if device.isPixelBuds {
                pixelBudsFeatures
            } else {
                sonyFeatures
                    .padding(.horizontal, SonyBarTheme.horizontalPadding)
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

    // MARK: - Volume Section

    private var volumeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(device.isPixelBuds ? "Output Volume" : "Volume") {
                if device.isPixelBuds {
                    Text(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume.rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(systemAudio.isMuted ? Color.red : Color.secondary)
                } else {
                    HStack(spacing: 5) {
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
                }
            }

            if device.isPixelBuds {
                HStack(spacing: 8) {
                    Button {
                        systemAudio.setMuted(!systemAudio.isMuted)
                    } label: {
                        Image(systemName: systemAudio.isMuted ? "speaker.slash.fill" : "speaker.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(systemAudio.isMuted ? Color.red : Color.secondary)
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
                    .help(systemAudio.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(systemAudio.isMuted ? "Unmute output volume" : "Mute output volume")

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

                    Button {
                        systemAudio.setVolume(percent: min(100, systemAudio.outputVolume + 5))
                    } label: {
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
                    .disabled(systemAudio.outputVolume >= 100)
                    .accessibilityLabel("Increase output volume by 5 percent")
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        let next = max(0, Int(volumeSlider.rounded()) - 1)
                        volumeSlider = Double(next)
                        onVolumeChange(next)
                    } label: {
                        Image(systemName: "speaker.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
                    .disabled(Int(volumeSlider.rounded()) <= 0)
                    .accessibilityLabel("Decrease headphone volume")

                    Slider(value: $volumeSlider, in: 0...30, step: 1) { editing in
                        isDraggingVolume = editing
                        if !editing {
                            onVolumeChange(Int(volumeSlider.rounded()))
                        }
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Headphone Volume")
                    .accessibilityValue("\(Int(volumeSlider.rounded())) of 30")

                    Button {
                        let next = min(30, Int(volumeSlider.rounded()) + 1)
                        volumeSlider = Double(next)
                        onVolumeChange(next)
                    } label: {
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(HoverIconButtonStyle(size: 20, cornerRadius: 5))
                    .disabled(Int(volumeSlider.rounded()) >= 30)
                    .accessibilityLabel("Increase headphone volume")
                }
            }
        }
    }

    // MARK: - Sony Features

    private var sonyFeatures: some View {
        VStack(alignment: .leading, spacing: 2) {
            ControlCenterToggleRow(
                "Speak-to-Chat",
                systemImage: "bubble.left.and.text.bubble.right",
                isOn: Binding(
                    get: { device.speakToChatEnabled },
                    set: { onSpeakToChatToggle($0) }
                )
            )
            .help("Preserves sensitivity and timeout configured in Sony Sound Connect")

            ControlCenterToggleRow(
                "DSEE Extreme",
                systemImage: "sparkles",
                isOn: Binding(
                    get: { device.dseeExtremeEnabled },
                    set: { onDSEEToggle($0) }
                )
            )

            if device.modelFamily != .wh1000xm6 {
                HStack(spacing: 8) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 13.5, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 18, alignment: .center)
                        .accessibilityHidden(true)

                    Text("Equalizer")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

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
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(maxWidth: 132)
                }
                .frame(minHeight: 26)
            }
        }
    }

    // MARK: - Pixel Buds Features

    private var pixelBudsFeatures: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader("Find My Pixel Buds") {
                    if device.isRinging {
                        HStack(spacing: 4) {
                            StatusDot(color: .red, size: 5.5, isPulsing: true)
                            Text("Ringing")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                    }
                }

                HStack(spacing: 2) {
                    ringSegment("Left", mask: 0x02, isStop: false)
                    ringSegment("Right", mask: 0x01, isStop: false)
                    ringSegment("Both", mask: 0x03, isStop: false)
                    ringSegment("Stop", mask: 0x00, isStop: true)
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }
            .padding(.horizontal, SonyBarTheme.horizontalPadding)

            ControlCenterMenuRow(
                "Pixel Buds Web Settings…",
                systemImage: "safari",
                trailingSystemImage: "arrow.up.right"
            ) {
                if let url = URL(string: "https://mypixelbuds.google.com") {
                    NSWorkspace.shared.open(url)
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func ringSegment(_ title: String, mask: UInt8, isStop: Bool) -> some View {
        let highlightStop = isStop && device.isRinging

        return Button {
            onRingPixelBuds(mask)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: highlightStop ? .semibold : .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
        }
        .buttonStyle(
            ControlCenterSegmentButtonStyle(
                isSelected: highlightStop,
                cornerRadius: 6.5,
                selectedColor: .red
            )
        )
    }
}
