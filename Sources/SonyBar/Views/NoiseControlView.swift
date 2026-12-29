import SwiftUI

public struct NoiseControlView: View {
    private let device: SonyDevice
    private let onModeChange: (NoiseControlMode) -> Void
    private let onAmbientLevelChange: (Int) -> Void
    private let onFocusVoiceToggle: (Bool) -> Void

    @State private var sliderValue: Double = 12
    @State private var isDraggingAmbient = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let ambientPresets: [(label: String, level: Int)] = [
        ("Low", 5),
        ("Mid", 12),
        ("Max", 20)
    ]

    public init(
        device: SonyDevice,
        onModeChange: @escaping (NoiseControlMode) -> Void,
        onAmbientLevelChange: @escaping (Int) -> Void,
        onFocusVoiceToggle: @escaping (Bool) -> Void
    ) {
        self.device = device
        self.onModeChange = onModeChange
        self.onAmbientLevelChange = onAmbientLevelChange
        self.onFocusVoiceToggle = onFocusVoiceToggle
    }

    private var showAmbientPanel: Bool {
        !device.isPixelBuds && device.noiseControlMode == .ambientSound
    }

    public var body: some View {
        SonyBarCard(padding: 12, cornerRadius: SonyBarTheme.cardCornerRadius) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Noise Control")

                HStack(spacing: 6) {
                    ForEach(Array(NoiseControlMode.allCases.enumerated()), id: \.element.id) { index, mode in
                        let isSelected = (device.noiseControlMode == mode)
                        let modeLabel = mode.label(for: device.modelFamily)

                        Button {
                            onModeChange(mode)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: mode.sfSymbolName)
                                    .font(.system(size: 15.5, weight: isSelected ? .semibold : .regular))
                                Text(modeLabel)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 11)
                            .padding(.bottom, 9)
                            .padding(.horizontal, 4)
                            .overlay(alignment: .topTrailing) {
                                KeyCapBadge("\(index + 1)", inverted: isSelected)
                                    .padding(.top, 4.5)
                                    .padding(.trailing, 4.5)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(
                            HoverTileButtonStyle(
                                isSelected: isSelected,
                                cornerRadius: SonyBarTheme.controlCornerRadius
                            )
                        )
                        .accessibilityLabel(modeLabel)
                        .accessibilityHint("Shortcut \(index + 1)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                if showAmbientPanel {
                    VStack(alignment: .leading, spacing: 8) {
                        Divider()
                            .opacity(0.6)

                        HStack {
                            Text("Ambient Sound Level")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(sliderValue.rounded())) / 20")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }

                        HStack(spacing: 5) {
                            ForEach(Self.ambientPresets, id: \.level) { preset in
                                let isPresetSelected = Int(sliderValue.rounded()) == preset.level
                                Button {
                                    sliderValue = Double(preset.level)
                                    onAmbientLevelChange(preset.level)
                                } label: {
                                    Text("\(preset.label) \(preset.level)")
                                        .font(.system(size: 10.5, weight: isPresetSelected ? .semibold : .medium, design: .rounded))
                                        .monospacedDigit()
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4.5)
                                }
                                .buttonStyle(
                                    HoverTileButtonStyle(
                                        isSelected: isPresetSelected,
                                        cornerRadius: 7
                                    )
                                )
                                .accessibilityLabel("\(preset.label), ambient level \(preset.level) of 20")
                                .accessibilityAddTraits(isPresetSelected ? .isSelected : [])
                            }
                        }

                        Slider(value: $sliderValue, in: 1...20, step: 1) { editing in
                            isDraggingAmbient = editing
                            if !editing {
                                onAmbientLevelChange(Int(sliderValue.rounded()))
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Ambient Sound Level")
                        .accessibilityValue("\(Int(sliderValue.rounded())) of 20")

                        Toggle(
                            "Voice Passthrough (Focus on Voice)",
                            isOn: Binding(
                                get: { device.focusOnVoice },
                                set: { onFocusVoiceToggle($0) }
                            )
                        )
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11.5))
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: device.noiseControlMode)
            .onAppear {
                sliderValue = Double(max(1, min(20, device.ambientLevel)))
            }
            .onChange(of: device.ambientLevel) { _, newValue in
                if !isDraggingAmbient {
                    sliderValue = Double(max(1, min(20, newValue)))
                }
            }
        }
    }
}
