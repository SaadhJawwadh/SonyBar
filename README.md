<p align="center">
  <img src="Assets/AppIcon.png" alt="SonyBar App Icon" width="120" height="120" />
</p>

<h1 align="center">SonyBar for macOS</h1>

<p align="center">
  <strong>Native Apple Silicon macOS menu bar controller and connection announcer for Sony WH-1000XM6, WF-1000XM6 / WF-1000 series, and Google Pixel Buds.</strong>
</p>

<p align="center">
  <img src="Assets/readme-preview.png" alt="SonyBar macOS Menu Bar Preview" width="840" />
</p>

## Highlights

- **Menu-Bar-Only & Auto-Hide**: Lives quietly in the macOS status bar (`LSUIElement`, no Dock icon) and automatically hides itself when no supported headphones are connected, reappearing the moment your headphones connect.
- **Instant Connection Announcements**: Speaks connection status aloud inside macOS (`NSSpeechSynthesizer`) and displays native macOS notification banners (`UNUserNotificationCenter`) as soon as your headphones connect, including live battery percentage.
- **Respects Mobile-App & Previous Session Settings**: On connect, SonyBar only reads (`GET`) your headset's live state and preserves existing settings configured in Sony Sound Connect or previous sessions (including Speak-to-Chat sensitivity and timeout).
- **Zero External Dependencies**: Built 100% with native Apple frameworks (`SwiftUI`, `AppKit`, `IOBluetooth`, `IOKit`, `CoreAudio`, `UserNotifications`, `ServiceManagement`).

## Supported Devices & Features

| Device Family | Protocol | Battery | Noise Control | Extra Controls |
| :--- | :--- | :--- | :--- | :--- |
| **Sony WH-1000XM6** | Sony MDR V2 (`0x19` NCASM) | Single % + Charging | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume (0–30), Speak-to-Chat, DSEE Extreme |
| **Sony WF-1000XM6** | Sony MDR V2 (`0x19` NCASM) | Left / Right / Case % + Charging | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume (0–30), Speak-to-Chat, DSEE Extreme |
| **Sony WH-1000XM5 / WF-1000XM5 / XM4** | Sony MDR V2 (`0x17` NCASM) | Single or L / R / Case % | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume, EQ Presets, Speak-to-Chat, DSEE Extreme |
| **Sony WH-1000XM4 / XM3 / WF-1000XM3** | Sony MDR V1 (`0x10` Battery) | Single or L / R / Case % | ANC / Ambient / Off | EQ Presets, DSEE |
| **Google Pixel Buds Pro 2 / Pro / A-Series / 2a** | Google Fast Pair RFCOMM + IOKit + CoreAudio | Left / Right / Case % + Active Buds + Time Left | ANC / Transparency / Off | Output Volume (0–100%) + Mute, Find My Pixel Buds (Ring L / R / Both / Stop), Web Settings shortcut |

## Build & Install on Apple Silicon (M1–M4)

Requires **macOS 14+** and **Xcode Command Line Tools** (`xcode-select --install`). Full Xcode is not required.

```bash
git clone https://github.com/SaadhJawwadh/SonyBar.git
cd SonyBar
chmod +x build_dmg.sh install.sh
./build_dmg.sh
```

- Compiles a Release `arm64` binary, builds `AppIcon.icns`, ad-hoc signs `dist/SonyBar.app`, and packages a macOS installer (`.dmg` or `.pkg`) inside `dist/`.
- To compile, install to `/Applications`, and launch in one step:

```bash
./install.sh
```

### First-Time macOS Permissions
1. **Bluetooth**: Click **Allow** when macOS asks for Bluetooth permission (*System Settings → Privacy & Security → Bluetooth*).
2. **Notifications**: Click **Allow** so macOS shows connection banners alongside spoken announcements.
3. **Multipoint Note**: Sony headphones allow one active MDR RFCOMM controller at a time. If Sony Sound Connect is actively open on your phone, close it briefly so your Mac can claim the control channel.

## Architecture & Protocol Credits

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full module layout and wire-protocol details.

Built upon community reverse-engineering and official open specifications:
- [andersnsouza/sony-xm6-web](https://github.com/andersnsouza/sony-xm6-web) — WH-1000XM6 V2 RFCOMM opcodes & init handshake
- [marconvcm/sony-device-center](https://github.com/marconvcm/sony-device-center) — Sony MDR V1/V2 framing & opcode safety
- [Google Fast Pair Specifications](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream) — Message Stream, Device Information, Device Action (Ring), and Hearable Controls (ANC)

*Independent open-source software. Not affiliated with or endorsed by Sony Corporation or Google LLC.*

## License

[MIT](LICENSE)
