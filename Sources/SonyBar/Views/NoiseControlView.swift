import SwiftUI

public struct NoiseControlView: View {
    private let device: SonyDevice
    private let onModeChange: (NoiseControlMode) -> Void
    private let onAmbientLevelChange: (Int) -> Void
    private let onFocusVoiceToggle: (Bool) -> Void

    @State private var sliderValue: Double = 12
    @State private var isDraggingAmbient = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    public var body: some View {
        SonyBarCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Noise Control")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    ForEach(Array(NoiseControlMode.allCases.enumerated()), id: \.element.id) { index, mode in
                        let isSelected = (device.noiseControlMode == mode)
                        let modeLabel = mode.label(for: device.modelFamily)

                        Button {
                            onModeChange(mode)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: mode.sfSymbolName)
                                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                                Text(modeLabel)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(HoverTileButtonStyle(isSelected: isSelected, cornerRadius: 9))
                        .help("\(modeLabel) (\(index + 1))")
                        .accessibilityLabel(modeLabel)
                        .accessibilityHint("Shortcut \(index + 1)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                if !device.isPixelBuds && device.noiseControlMode == .ambientSound {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Ambient Sound Level")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(sliderValue.rounded())) / 20")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }

                        Slider(value: $sliderValue, in: 1...20, step: 1) { editing in
                            isDraggingAmbient = editing
                            if !editing {
                                onAmbientLevelChange(Int(sliderValue.rounded()))
                            }
                        }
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
                    .padding(.top, 4)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: device.noiseControlMode)
        }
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
