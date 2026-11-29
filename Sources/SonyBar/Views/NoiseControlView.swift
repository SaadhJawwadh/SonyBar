import SwiftUI

public struct NoiseControlView: View {
    let device: SonyDevice
    let onModeChange: (NoiseControlMode) -> Void
    let onAmbientLevelChange: (Int) -> Void
    let onFocusVoiceToggle: (Bool) -> Void

    @State private var sliderValue: Double = 12

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Noise Control").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(NoiseControlMode.allCases) { mode in
                    let isSelected = (device.noiseControlMode == mode)
                    Button { onModeChange(mode) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.sfSymbolName).font(.system(size: 15))
                            Text(mode.label(for: device.modelFamily)).font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }.buttonStyle(.plain)
                }
            }

            if !device.isPixelBuds && device.noiseControlMode == .ambientSound {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Ambient Sound Level").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(sliderValue)) / 20").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    Slider(value: $sliderValue, in: 1...20, step: 1) { editing in
                        if !editing { onAmbientLevelChange(Int(sliderValue)) }
                    }
                    Toggle("Voice Passthrough (Focus on Voice)", isOn: Binding(get: { device.focusOnVoice }, set: { onFocusVoiceToggle($0) }))
                        .toggleStyle(.switch).controlSize(.small).font(.system(size: 11.5))
                }.padding(.top, 4)
            }
        }
        .padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { sliderValue = Double(device.ambientLevel) }
        .onChange(of: device.ambientLevel) { _, newValue in sliderValue = Double(newValue) }
    }
}
