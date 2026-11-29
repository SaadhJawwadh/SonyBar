import SwiftUI
import AppKit

public struct QuickTogglesView: View {
    let device: SonyDevice
    @ObservedObject var settings: AppSettings
    @ObservedObject var systemAudio: SystemAudioService
    let onVolumeChange: (Int) -> Void
    let onEQChange: (EQPreset) -> Void
    let onSpeakToChatToggle: (Bool) -> Void
    let onDSEEToggle: (Bool) -> Void
    let onRingPixelBuds: (UInt8) -> Void
    let onAnnounceNow: () -> Void

    @State private var volumeSlider: Double = 15

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(device.isPixelBuds ? "Pixel Buds Controls" : "Audio & Smart Features")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)

            if device.isPixelBuds {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Button { systemAudio.setMuted(!systemAudio.isMuted) } label: {
                            Image(systemName: systemAudio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 12)).foregroundStyle(systemAudio.isMuted ? .red : .primary)
                        }.buttonStyle(.plain)
                        Text("Output Volume").font(.system(size: 12))
                        Spacer()
                        Text(systemAudio.isMuted ? "Muted" : "\(Int(systemAudio.outputVolume))%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { systemAudio.outputVolume }, set: { systemAudio.setVolume(percent: $0) }), in: 0...100, step: 1)
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Label("Find My Pixel Buds", systemImage: "bell.badge.waveform").font(.system(size: 12))
                    HStack(spacing: 5) {
                        Button("Ring L") { onRingPixelBuds(0x02) }.buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                        Button("Ring R") { onRingPixelBuds(0x01) }.buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                        Button("Both") { onRingPixelBuds(0x03) }.buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                        Button("Stop") { onRingPixelBuds(0x00) }.buttonStyle(.borderedProminent).tint(device.isRinging ? .red : .secondary).controlSize(.small).frame(maxWidth: .infinity)
                    }
                }
                Button {
                    if let url = URL(string: "https://mypixelbuds.google.com") { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open Pixel Buds Web Settings (EQ & Firmware)", systemImage: "safari").font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.small)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("Headphone Volume", systemImage: "speaker.wave.2").font(.system(size: 12))
                        Spacer()
                        Text("\(Int(volumeSlider)) / 30").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $volumeSlider, in: 0...30, step: 1) { editing in
                        if !editing { onVolumeChange(Int(volumeSlider)) }
                    }
                }
                if device.modelFamily != .wh1000xm6 {
                    Divider()
                    HStack {
                        Label("Equalizer", systemImage: "slider.vertical.3").font(.system(size: 12))
                        Spacer()
                        Picker("", selection: Binding(get: { device.eqPreset }, set: { onEQChange($0) })) {
                            ForEach(EQPreset.allCases) { preset in Text(preset.displayName).tag(preset) }
                        }.labelsHidden().frame(width: 145)
                    }
                }
                Divider()
                Toggle(isOn: Binding(get: { device.speakToChatEnabled }, set: { onSpeakToChatToggle($0) })) {
                    Label("Speak-to-Chat", systemImage: "bubble.left.and.text.bubble.right").font(.system(size: 12))
                }
                Toggle(isOn: Binding(get: { device.dseeExtremeEnabled }, set: { onDSEEToggle($0) })) {
                    Label("DSEE Extreme", systemImage: "sparkles").font(.system(size: 12))
                }
            }

            Divider()
            Toggle(isOn: $settings.speakOnConnect) { Label("Announce on Connect", systemImage: "megaphone").font(.system(size: 12)) }
            Button(action: onAnnounceNow) {
                Label("Announce Status Now", systemImage: "speaker.wave.3.fill").font(.system(size: 11.5, weight: .medium)).frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).controlSize(.small).padding(.top, 2)
        }
        .toggleStyle(.switch).controlSize(.small).padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { volumeSlider = Double(device.volume); systemAudio.refresh() }
        .onChange(of: device.volume) { _, newValue in volumeSlider = Double(newValue) }
    }
}
