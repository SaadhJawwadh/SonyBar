<p align="center">
  <img src="Assets/AppIcon.png" alt="SonyBar App Icon" width="120" height="120" />
</p>

<h1 align="center">SonyBar for macOS</h1>

<p align="center">
  <strong>Native Apple Silicon macOS menu bar controller, connection announcer, and self-updating utility for Sony headphones and Google Pixel Buds (v1.5.5).</strong>
</p>

<p align="center">
  <img src="Assets/readme-preview.png" alt="SonyBar macOS Menu Bar Preview" width="840" />
</p>

## What's New in v1.5.5

- **Native macOS 26 Liquid Glass UI**: Adopted `NSGlassEffectView` for the popover shell, direct `.glassEffect` interactive controls (`GlassEffectContainer` batching without distortion), concentric squircle geometry, equal-height Noise Control tiles, smooth continuous sliders without tick marks, spring physics, and Force Touch haptics — with automatic `NSVisualEffectView` fallback on macOS 14–15.
- **High-CPU Runaway Fix**: Guarded re-entrant Bluetooth connect events (`2.0s` debounce), batched multi-field `SonyDevice` mutations, diffed `NSStatusItem` presentations, moved connect/disconnect off the MainActor, and gated polling strictly by device capabilities.
- **Mandatory Ed25519 OTA Signing**: Enforces `SHA256SUMS.txt.sig` verification via `CryptoKit` against the pinned public key (inline asset digests cannot bypass signature checks), adds anti-downgrade bundle version validation, persisted ETag endpoints, and **Retry** / **Dismiss** recovery banners.
- **Active-Only UX & Fixed Scroll Layout**: Added 3-mode menu bar visibility (**Always**, **When Headphones Connected**, **When Used as Audio Output**), **Only show connected devices** with a compact `⋯` reconnect menu for disconnected paired devices, active-only earbud battery pills, and a top-anchored AppKit `NSScrollView` + `FlippedDocumentView` layout.
- **Zero-Warning Swift 6 Build**: Migrated voice announcements from deprecated `NSSpeechSynthesizer` to `AVSpeechSynthesizer` with cached voices, and added MAC-priority `AudioDeviceMatcher` routing.

## What's New in v1.5.4

- **Rounded Frosted-Glass Popover & Top-Anchored Sizing**: Replaced SwiftUI `MenuBarExtra(.window)` with a native AppKit `NSStatusItem` and borderless floating `NSPanel` using `NSVisualEffectView` (`.popover` material, `16pt` continuous squircle corners, compositor drop shadow, and adaptive hairline rim) pinned `6pt` below the menu bar icon across all tab switches — plus a right-click quick menu (`Refresh Devices`, `Settings…`, `Quit SonyBar`).
- **Flush-Right Switches & Rounded Segmented Tabs**: Added `AlignedToggleRow` so every toggle across controls and inline 4-tab Settings (`General`, `Voice`, `Updates`, `System`) aligns flush right, and replaced the boxy stock dark-mode segmented control with a rounded continuous `PopoverSegmentedBar`.
- **Cleaner Visual Hierarchy & Compact Logs**: Removed harsh edge-to-edge header/footer dividers, elevated the active Device Header card, refined inner pill borders, pinned diagnostics log timestamps to compact `24h` POSIX `HH:mm:ss` format, and balanced footer action buttons.

## What's New in v1.5.0

- **Built-In OTA Self-Updating**: Checks GitHub Releases using conditional `If-None-Match` ETag caching, enforces a trusted HTTPS host allowlist (including redirects), verifies Ed25519 signatures (`SHA256SUMS.txt.sig` against a pinned `CryptoKit` public key) plus streaming SHA-256 digests, validates `CFBundleIdentifier`, version/anti-downgrade, and `codesign --verify --deep --strict`, and atomically swaps `SonyBar.app` with rollback on failure (falling back to `.pkg`/`.dmg` installers when needed).
- **Expanded Device Lineup & SDP Auto-Detection**: Supports WH/WF-1000XM6, V2/V1 Sony over-ear & earbud families (LinkBuds, ULT WEAR, WH-CH, WF-C, WF-SP800N, INZONE Buds, XB910N/XB900N, MDR-1000X), and Google Pixel Buds — plus SDP UUID fallback to detect renamed headphones.
- **Live CoreAudio Sync & 1-Click Audio Routing**: Listens live to macOS default output device, volume, and mute changes, and surfaces a 1-click **Route Audio Here** action whenever a connected headset is not the current output device.
- **Keyboard Shortcuts**: Optional global Carbon hotkeys (`⌃⌥N`, `⌃⌥S`, `⌃⌥B`) and popover shortcuts (`1`/`2`/`3`, `⌘R`, `⌘,`, `⌘Q`).
- **Low-Battery Alerts & Menu Bar Styles**: Configurable 10–30% threshold with optional spoken alerts, charging suppression, `+5%` hysteresis reset, and 3 menu bar display styles (`Icon & Battery`, `Icon Only`, `Compact`).
- **4-Tab Settings, Diagnostics & Reopen-to-Reveal**: Organized into `General`, `Voice`, `Updates`, and `System` tabs with a live reverse-chronological diagnostics viewer, copyable system report, notification authorization status, Login Items approval guidance, and reopen-to-reveal behavior when the status icon is auto-hidden.

## Highlights

- **Menu-Bar-Only & Auto-Hide**: Runs as an `LSUIElement` agent (no Dock icon), automatically hides its status icon when no supported headphones are connected, and reveals itself immediately on reconnect or app reopen.
- **Instant Connection & Battery Announcements**: Speaks status aloud (`AVSpeechSynthesizer`, configurable voice, rate, and volume) and delivers native `UNUserNotificationCenter` banners with live battery telemetry and deduplicated update notifications.
- **Safe, Non-Destructive Defaults**: On-connect noise control defaults to **Keep Headset Setting** (strictly `GET`-only), preserving phone-app and prior-session settings including XM6 Speak-to-Chat sensitivity and timeout. An opt-in on-connect mode preference (`Noise Canceling`, `Ambient Sound`, `Off`) is available in `Settings → General`.
- **Zero External Dependencies**: Built purely with native Apple frameworks (`SwiftUI`, `AppKit`, `IOBluetooth`, `IOKit`, `CoreAudio`, `AudioToolbox`, `AVFoundation`, `UserNotifications`, `ServiceManagement`, `Carbon`, `CryptoKit`, `Combine`).

## Supported Devices & Features

| Device Family | Models | Protocol | Battery | Noise Control | Extra Controls |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Sony Flagship (XM6)** | `WH-1000XM6`, `WF-1000XM6` | Sony MDR V2 (`0x19` NCASM) | Single or L / R / Case % + Charging | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume (0–30), Speak-to-Chat, DSEE Extreme |
| **Sony Over-Ear (V2)** | `WH-1000XM5`, `WH-CH720N`, `WH-CH520`, `ULT WEAR`, `WH-ULT900N`, `WH-XB910N` | Sony MDR V2 (`0x17` NCASM) | Single % + Charging | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume (0–30), EQ Presets, Speak-to-Chat, DSEE Extreme |
| **Sony Over-Ear (V1)** | `WH-1000XM4`, `WH-1000XM3`, `WH-1000XM2`, `MDR-1000X`, `WH-XB900N` | Sony MDR V1 (`0x10`/`0x11` Battery) | Single % + Charging | ANC / Ambient (1–20) / Off | EQ Presets, DSEE |
| **Sony Earbuds (V2)** | `WF-1000XM5`, `WF-1000XM4`, `LinkBuds S`, `LinkBuds Fit`, `LinkBuds Open`, `LinkBuds`, `WF-C710N`, `WF-C700N`, `WF-C510`, `WF-C500`, `WF-SP800N`, `INZONE Buds` | Sony MDR V2 (`0x17` NCASM) | Left / Right / Case % + Charging | ANC / Ambient (1–20) / Focus on Voice / Off | Headphone Volume (0–30), EQ Presets, Speak-to-Chat, DSEE Extreme |
| **Sony Earbuds (V1)** | Remaining `WF-1000` series (e.g. `WF-1000XM3`) | Sony MDR V1 (`0x10`/`0x11` Battery) | Left / Right / Case % + Charging | ANC / Ambient (1–20) / Off | EQ Presets, DSEE |
| **Google Pixel Buds** | Pixel Buds Pro 2 / Pro / A-Series / 2a | Google Fast Pair RFCOMM + IOKit + CoreAudio | Left / Right / Case % + Active Buds + Time Left | ANC / Transparency / Off | Live Output Volume (0–100%) + Mute, Ring L / R / Both / Stop, Web Settings shortcut |

*Renamed headphones are detected automatically via Bluetooth SDP UUID queries (`956C7B26-...`, `96CC203E-...`, and `DF21FE2C-...`).*

## Keyboard Shortcuts

### Global Shortcuts (Optional — enable in `Settings → General`)
| Shortcut | Action |
| :--- | :--- |
| `⌃⌥N` | Cycle Noise Control mode |
| `⌃⌥S` | Toggle Speak-to-Chat (Sony) / Mute (Pixel Buds) |
| `⌃⌥B` | Announce Status & Battery |

### Popover Shortcuts
| Shortcut | Action |
| :--- | :--- |
| `1` / `2` / `3` | Switch Noise Control mode (when connected and outside Settings) |
| `⌘R` | Refresh Bluetooth devices & telemetry |
| `⌘,` | Toggle Settings |
| `Esc` | Close inline Settings |
| `⌘Q` | Quit SonyBar |

## Settings & Diagnostics

- **General**: 3-mode menu bar visibility (**Always**, **When Headphones Connected**, **When Used as Audio Output**), **Only show connected devices**, menu bar display style (`Icon & Battery`, `Icon Only`, `Compact`), Launch at Login (with macOS approval guidance), on-connect noise control preference, low-battery alert toggle/threshold (`10–30%`) and spoken alert toggle, and optional global hotkeys.
- **Voice**: Announcement toggles, live notification authorization status with link to System Settings when denied, English voice selector, speech rate (`0.35–0.65`) and volume (`0.2–1.0`) sliders, and **Test Connection Announcement**.
- **Updates**: Current version badge, automatic check toggle, beta/pre-release toggle, last check timestamp, **Check for Updates**, **GitHub Releases**, and inline update banner (`Update Now`, `Skip`, download progress/cancel, retry).
- **System**: Live Bluetooth/connection/protocol/hotkey status grid, monospace diagnostics log viewer (`BT`, `PROTO`, `AUDIO`, `OTA`, `KEY`, `SYS`), **Copy Report**, and **Clear**.

## Build, Install & Release

Requires **macOS 14+** and **Xcode Command Line Tools** (`xcode-select --install`). Full Xcode is optional (needed only to run SwiftPM tests locally).

```bash
git clone https://github.com/SaadhJawwadh/SonyBar.git
cd SonyBar
chmod +x build_dmg.sh install.sh
./build_dmg.sh
```

`./build_dmg.sh` reads the version dynamically from `Resources/Info.plist`, compiles a Release `arm64` binary, builds `AppIcon.icns`, ad-hoc signs `dist/SonyBar.app`, verifies `codesign --verify --deep --strict`, and emits:
- `dist/SonyBar-<version>-arm64.zip` (OTA update bundle via `ditto`)
- `dist/SonyBar-<version>-arm64.dmg` (or `.pkg` fallback if `hdiutil` is unavailable)
- `dist/SHA256SUMS.txt` (SHA-256 digests with basenames only)
- `dist/SHA256SUMS.txt.sig` (Ed25519 signature via `scripts/ota_sign.swift`, signed when `SONYBAR_OTA_SIGNING_KEY`, `SONYBAR_OTA_SIGNING_KEY_FILE`, or the macOS Keychain entry `com.sonybar.ota.ed25519` is present; enforce with `--require-ota-signature`)

To build, install to `/Applications/SonyBar.app`, and launch in one command:

```bash
./install.sh
```

### CI & Automated Releases
`.github/workflows/ci-release.yml` runs on `macos-26`:
- **`ci`** (`push` to `main`, `v*` tags, `pull_request`): lints `Resources/Info.plist`, runs `bash -n build_dmg.sh install.sh`, executes `swift test`, builds Release `arm64`, runs `./build_dmg.sh`, verifies `SHA256SUMS.txt`, and uploads build artifacts.
- **`release`** (`v*` tag pushes): confirms the tag matches `CFBundleShortVersionString`, rebuilds release artifacts, and creates/updates the GitHub Release via `gh release` (automatically marking hyphenated tags as `--prerelease`).

### First-Time macOS Permissions
1. **Bluetooth**: Click **Allow** when prompted (*System Settings → Privacy & Security → Bluetooth*).
2. **Notifications**: Click **Allow** so macOS shows connection, low-battery, and update banners alongside spoken announcements.
3. **Multipoint Note**: Sony headphones permit one active MDR RFCOMM controller at a time. Close Sony Sound Connect briefly if your phone holds the control channel.

## Architecture & Protocol Credits

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full v1.5.5 module layout, protocol safety invariants, stability engineering, and OTA security design.

Built upon community reverse-engineering and official open specifications:
- [andersnsouza/sony-xm6-web](https://github.com/andersnsouza/sony-xm6-web) — WH-1000XM6 V2 RFCOMM opcodes & init handshake
- [marconvcm/sony-device-center](https://github.com/marconvcm/sony-device-center) — Sony MDR V1/V2 framing & opcode safety
- [Google Fast Pair Specifications](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream) — Message Stream, Device Information, Device Action (Ring), and Hearable Controls (ANC)

*Independent open-source software. Not affiliated with or endorsed by Sony Corporation or Google LLC.*

## License

[MIT](LICENSE)
