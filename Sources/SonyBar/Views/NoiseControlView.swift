import SwiftUI

public struct NoiseControlView: View {
    private let device: SonyDevice
    private let onModeChange: (NoiseControlMode) -> Void
    private let onAmbientLevelChange: (Int) -> Void
    private let onFocusVoiceToggle: (Bool) -> Void

    @Namespace private var modeNamespace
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

                modeTilesContainer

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
                                .contentTransition(.numericText())
                                .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: Int(sliderValue.rounded()))
                        }

                        Slider(value: $sliderValue, in: 1...20) { editing in
                            isDraggingAmbient = editing
                            if !editing {
                                let snapped = Int(sliderValue.rounded())
                                sliderValue = Double(snapped)
                                SonyBarHaptics.tap()
                                onAmbientLevelChange(snapped)
                            }
                        }
                        .onChange(of: Int(sliderValue.rounded())) { _, _ in
                            if isDraggingAmbient {
                                SonyBarHaptics.selection()
                            }
                        }
                        .accessibilityLabel("Ambient Sound Level")
                        .accessibilityValue("\(Int(sliderValue.rounded())) of 20")

                        AlignedToggleRow(
                            "Voice Passthrough (Focus on Voice)",
                            isOn: Binding(
                                get: { device.focusOnVoice },
                                set: { onFocusVoiceToggle($0) }
                            )
                        )
                    }
                    .padding(.top, 4)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: device.noiseControlMode)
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

    @ViewBuilder
    private var modeTilesContainer: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                modeTilesRow(useLiquidGlass: true)
            }
        } else {
            modeTilesRow(useLiquidGlass: false)
        }
        #else
        modeTilesRow(useLiquidGlass: false)
        #endif
    }

    private func modeTilesRow(useLiquidGlass: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(NoiseControlMode.allCases.enumerated()), id: \.element.id) { index, mode in
                let isSelected = (device.noiseControlMode == mode)
                let modeLabel = mode.label(for: device.modelFamily)

                NoiseModeTileButton(
                    mode: mode,
                    label: modeLabel,
                    shortcutHint: index + 1,
                    isSelected: isSelected,
                    useLiquidGlass: useLiquidGlass,
                    namespace: modeNamespace
                ) {
                    if device.noiseControlMode != mode {
                        SonyBarHaptics.selection()
                    }
                    if reduceMotion {
                        onModeChange(mode)
                    } else {
                        withAnimation(SonyBarTheme.liquidSpring) {
                            onModeChange(mode)
                        }
                    }
                }
            }
        }
    }
}

private struct NoiseModeTileButton: View {
    let mode: NoiseControlMode
    let label: String
    let shortcutHint: Int
    let isSelected: Bool
    let useLiquidGlass: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let tileLabel = VStack(spacing: 4) {
            Image(systemName: mode.sfSymbolName)
                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                .frame(width: 22, height: 20, alignment: .center)
                .symbolEffect(.bounce.up.byLayer, value: isSelected)
            Text(label)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
        .contentShape(shape)

        Button(action: action) {
            styledTile(tileLabel, in: shape)
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.4) : Color.primary.opacity(0.24),
                                lineWidth: 0.75
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.96))
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .help("\(label) (\(shortcutHint))")
        .accessibilityLabel(label)
        .accessibilityHint("Shortcut \(shortcutHint)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func styledTile<Label: View>(_ tileLabel: Label, in shape: RoundedRectangle) -> some View {
        #if compiler(>=6.2)
        if useLiquidGlass, #available(macOS 26.0, *) {
            tileLabel
                .glassEffect(
                    isSelected
                        ? .regular.tint(.accentColor).interactive()
                        : .clear.interactive(),
                    in: shape
                )
                .glassEffectID(mode.id, in: namespace)
        } else {
            tileLabel.background { legacyBackground(in: shape) }
        }
        #else
        tileLabel.background { legacyBackground(in: shape) }
        #endif
    }

    private func legacyBackground(in shape: RoundedRectangle) -> some View {
        if isSelected {
            return AnyView(
                shape
                    .fill(Color.accentColor)
                    .matchedGeometryEffect(id: "activeNoiseMode", in: namespace)
            )
        }
        return AnyView(
            shape.fill(isHovered ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.12))
        )
    }
}
