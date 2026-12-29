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
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Noise Control")

            HStack(spacing: 3) {
                ForEach(Array(NoiseControlMode.allCases.enumerated()), id: \.element.id) { index, mode in
                    let isSelected = (device.noiseControlMode == mode)
                    let modeLabel = mode.label(for: device.modelFamily)

                    Button {
                        onModeChange(mode)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: mode.sfSymbolName)
                                .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                .symbolRenderingMode(isSelected ? .monochrome : .hierarchical)
                            Text(modeLabel)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(
                        ControlCenterSegmentButtonStyle(
                            isSelected: isSelected,
                            cornerRadius: SonyBarTheme.controlCornerRadius
                        )
                    )
                    .help("\(modeLabel) (\(index + 1))")
                    .accessibilityLabel(modeLabel)
                    .accessibilityHint("Shortcut \(index + 1)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            if showAmbientPanel {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Ambient Level")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 4)

                        HStack(spacing: 3) {
                            ForEach(Self.ambientPresets, id: \.level) { preset in
                                let isPresetSelected = Int(sliderValue.rounded()) == preset.level
                                Button {
                                    sliderValue = Double(preset.level)
                                    onAmbientLevelChange(preset.level)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 10, weight: isPresetSelected ? .semibold : .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(isPresetSelected ? Color.white : Color.secondary)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(isPresetSelected ? Color.accentColor : Color.primary.opacity(0.06))
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(preset.label), ambient level \(preset.level) of 20")
                                .accessibilityAddTraits(isPresetSelected ? .isSelected : [])
                            }
                        }

                        Text("\(Int(sliderValue.rounded()))/20")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 32, alignment: .trailing)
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

                    ControlCenterToggleRow(
                        "Focus on Voice",
                        systemImage: "person.wave.2",
                        isOn: Binding(
                            get: { device.focusOnVoice },
                            set: { onFocusVoiceToggle($0) }
                        )
                    )
                }
                .padding(.top, 2)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, SonyBarTheme.horizontalPadding)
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
