<p align="center">
  <img src="Assets/AppIcon.png" alt="SonyBar App Icon" width="120" height="120" />
</p>

<h1 align="center">SonyBar — Sony Headphones &amp; Pixel Buds Controller for macOS</h1>

<p align="center">
  <strong>Free, open-source macOS menu bar app and Sony Sound Connect / Headphones Connect alternative for Mac — featuring native macOS 26 Tahoe Liquid Glass, live battery percentage, ANC &amp; Ambient Sound controls, EQ, Speak-to-Chat, Find My Pixel Buds, and spoken connection alerts.</strong>
</p>

<p align="center">
  <a href="https://github.com/SaadhJawwadh/SonyBar/releases/latest"><img src="https://img.shields.io/github/v/release/SaadhJawwadh/SonyBar?style=flat-square&label=Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%E2%80%A2%20Tahoe%20Liquid%20Glass-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Tahoe Liquid Glass" />
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20(arm64)-34C759?style=flat-square" alt="Apple Silicon arm64" />
  <a href="https://github.com/SaadhJawwadh/SonyBar/releases"><img src="https://img.shields.io/github/downloads/SaadhJawwadh/SonyBar/total?style=flat-square&label=Downloads&color=FF9500" alt="Total Downloads" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/SaadhJawwadh/SonyBar?style=flat-square&color=8E8E93" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="https://github.com/SaadhJawwadh/SonyBar/releases/latest"><strong>⬇ Download Latest Release (.dmg)</strong></a>
  &nbsp;·&nbsp;
  <a href="#supported-headphones--earbuds">Supported Models</a>
  &nbsp;·&nbsp;
  <a href="#quick-install">Quick Install</a>
  &nbsp;·&nbsp;
  <a href="#faq--troubleshooting">FAQ</a>
</p>

<p align="center">
  <img src="Assets/readme-preview.png" alt="SonyBar macOS Menu Bar Preview showing WH-1000XM6 battery, ANC, Ambient Sound, Volume, Speak-to-Chat, and DSEE Extreme controls" width="840" />
</p>

## Quick Install

### Option 1: Download Prebuilt `.dmg` (Recommended)
1. Download **`SonyBar-1.5.5-arm64.dmg`** from the [latest GitHub Release](https://github.com/SaadhJawwadh/SonyBar/releases/latest).
2. Open the `.dmg` and drag **SonyBar.app** into **Applications**.
3. Launch **SonyBar** from Applications or Spotlight, then allow **Bluetooth** and **Notifications** permissions when prompted.

> **Gatekeeper Note (ad-hoc signed open-source app):** If macOS displays *"SonyBar cannot be verified"*, either open **System Settings → Privacy & Security → Open Anyway**, or run:
> ```bash
> xattr -cr /Applications/SonyBar.app
> ```

### Option 2: Build & Install from Source
Requires **macOS 14+** (Apple Silicon `arm64`) and **Xcode Command Line Tools** (`xcode-select --install`).

```bash
git clone https://github.com/SaadhJawwadh/SonyBar.git
cd SonyBar
chmod +x build_dmg.sh install.sh
./install.sh
```

## Why SonyBar?

Sony doesn't offer an official **Sony Sound Connect** (formerly **Sony Headphones Connect**) desktop app for macOS. SonyBar fills that gap natively in pure SwiftUI/AppKit with zero external dependencies and minimal CPU/RAM overhead:

- **AirPods-Style Menu Bar Battery Indicator**: Displays live headset battery percentage right in the macOS menu bar — single readout for over-ear headphones or **Left / Right / Case** breakdown for earbuds (with charging bolts, active-only bud pills, and IOKit fallback).
- **1-Click Noise Control (ANC / Ambient / Transparency / Off)**: Switch Active Noise Cancellation, Ambient Sound (levels 1–20 + Focus on Voice), Transparency, or Off directly from the menu bar popover or global keyboard shortcuts.
- **Native macOS 26 Tahoe Liquid Glass**: Designed with `NSGlassEffectView`, interactive `.glassEffect` controls, concentric squircle radii, smooth continuous sliders without tick clutter, spring animations, and Force Touch trackpad haptics — with automatic frosted `NSVisualEffectView` fallback on macOS 14 Sonoma and 15 Sequoia.
- **Smart Auto-Hide Menu Bar UX**: Choose when SonyBar appears in the menu bar (**Always**, **When Headphones Connected**, or **When Used as Audio Output**), and keep the popover clean by hiding disconnected paired devices behind a compact `⋯` reconnect menu.
- **Audio & Smart Controls**: Adjust **Headphone Volume (0–30)**, **EQ Presets**, **Speak-to-Chat** (preserving your phone-app sensitivity and timeout settings), **DSEE Extreme**, and **Find My Pixel Buds** (Ring Left / Right / Both / Stop).
- **1-Click macOS CoreAudio Output Routing**: Live output/volume/mute syncing with a **Route Here** action whenever a connected headset isn't the active Mac audio output.
- **Spoken Connection & Battery Alerts**: Speaks connect/disconnect status and low-battery warnings aloud via `AVSpeechSynthesizer` (custom voice, rate, and volume) alongside native macOS notifications.
- **Cryptographically Verified In-App Updates**: Built-in OTA updater checks GitHub Releases and enforces **Ed25519 signature verification** (`SHA256SUMS.txt.sig` against a pinned `CryptoKit` public key), streaming SHA-256 digests, and anti-downgrade checks.
- **Zero Electron, Zero Dependencies**: Runs as a lightweight `LSUIElement` agent (no Dock icon) built purely on Apple frameworks (`SwiftUI`, `AppKit`, `IOBluetooth`, `IOKit`, `CoreAudio`, `AudioToolbox`, `AVFoundation`, `UserNotifications`, `ServiceManagement`, `Carbon`, `CryptoKit`, `Combine`).

## What's New in v1.5.5

- **Native macOS 26 Liquid Glass UI**: Adopted `NSGlassEffectView` for the popover shell, direct `.glassEffect` interactive controls (`GlassEffectContainer` batching without distortion), concentric squircle geometry, equal-height Noise Control tiles, smooth continuous sliders without tick marks, spring physics, and Force Touch haptics — with automatic `NSVisualEffectView` fallback on macOS 14–15.
- **High-CPU Runaway Fix**: Guarded re-entrant Bluetooth connect events (`2.0s` debounce), batched multi-field `SonyDevice` mutations, diffed `NSStatusItem` presentations, moved connect/disconnect off the MainActor, and gated polling strictly by device capabilities.
- **Mandatory Ed25519 OTA Signing**: Enforces `SHA256SUMS.txt.sig` verification via `CryptoKit` against the pinned public key (inline asset digests cannot bypass signature checks), adds anti-downgrade bundle version validation, persisted ETag endpoints, and **Retry** / **Dismiss** recovery banners.
- **Active-Only UX & Fixed Scroll Layout**: Added 3-mode menu bar visibility (**Always**, **When Headphones Connected**, **When Used as Audio Output**), **Only show connected devices** with a compact `⋯` reconnect menu for disconnected paired devices, active-only earbud battery pills, and a top-anchored AppKit `NSScrollView` + `FlippedDocumentView` layout.
- **Zero-Warning Swift 6 Build**: Migrated voice announcements from deprecated `NSSpeechSynthesizer` to `AVSpeechSynthesizer` with cached voices, and added MAC-priority `AudioDeviceMatcher` routing.

<details>
<summary><strong>Previous Releases (v1.5.4, v1.5.0)</strong></summary>

### v1.5.4
- **Rounded Frosted-Glass Popover & Top-Anchored Sizing**: Replaced SwiftUI `MenuBarExtra(.window)` with a native AppKit `NSStatusItem` and borderless floating `NSPanel` using `NSVisualEffectView` (`.popover` material, `16pt` continuous squircle corners, compositor drop shadow, and adaptive hairline rim) pinned `6pt` below the menu bar icon across all tab switches — plus a right-click quick menu (`Refresh Devices`, `Settings…`, `Quit SonyBar`).
- **Flush-Right Switches & Rounded Segmented Tabs**: Added `AlignedToggleRow` so every toggle across controls and inline 4-tab Settings (`General`, `Voice`, `Updates`, `System`) aligns flush right, and replaced the boxy stock dark-mode segmented control with a rounded continuous `PopoverSegmentedBar`.
- **Cleaner Visual Hierarchy & Compact Logs**: Removed harsh edge-to-edge header/footer dividers, elevated the active Device Header card, refined inner pill borders, pinned diagnostics log timestamps to compact `24h` POSIX `HH:mm:ss` format, and balanced footer action buttons.

### v1.5.0
- **Built-In OTA Self-Updating**: Checks GitHub Releases using conditional `If-None-Match` ETag caching, enforces a trusted HTTPS host allowlist (including redirects), verifies SHA-256 digests and `codesign --verify --deep --strict`, and atomically swaps `SonyBar.app` with rollback on failure (falling back to `.pkg`/`.dmg` installers when needed).
- **Expanded Device Lineup & SDP Auto-Detection**: Supports WH/WF-1000XM6, V2/V1 Sony over-ear & earbud families (LinkBuds, ULT WEAR, WH-CH, WF-C, WF-SP800N, INZONE Buds, XB910N/XB900N, MDR-1000X), and Google Pixel Buds — plus SDP UUID fallback to detect renamed headphones.
- **Live CoreAudio Sync & 1-Click Audio Routing**: Listens live to macOS default output device, volume, and mute changes, and surfaces a 1-click **Route Audio Here** action whenever a connected headset is not the current output device.
- **Keyboard Shortcuts**: Optional global Carbon hotkeys (`⌃⌥N`, `⌃⌥S`, `⌃⌥B`) and popover shortcuts (`1`/`2`/`3`, `⌘R`, `⌘,`, `⌘Q`).
- **Low-Battery Alerts & Menu Bar Styles**: Configurable 10–30% threshold with optional spoken alerts, charging suppression, `+5%` hysteresis reset, and 3 menu bar display styles (`Icon & Battery`, `Icon Only`, `Compact`).
- **4-Tab Settings, Diagnostics & Reopen-to-Reveal**: Organized into `General`, `Voice`, `Updates`, and `System` tabs with a live reverse-chronological diagnostics viewer, copyable system report, notification authorization status, Login Items approval guidance, and reopen-to-reveal behavior when the status icon is auto-hidden.

</details>

## Supported Headphones & Earbuds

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

- **General**: 3-mode menu bar visibility (**Always**, **When Headphones Connected**, **When Used as Audio Output**), **Only show connected devices**, menu bar display style (`Icon & Battery`, `Icon Only`, `Compact`), Launch at Login (with macOS approval guidance), on-connect noise control preference (defaults to **Keep Headset Setting**, strictly read-only on connect), low-battery alert toggle/threshold (`10–30%`) and spoken alert toggle, and optional global hotkeys.
- **Voice**: Announcement toggles, live notification authorization status with link to System Settings when denied, English voice selector, speech rate (`0.35–0.65`) and volume (`0.2–1.0`) sliders, and **Test Connection Announcement**.
- **Updates**: Current version badge, automatic check toggle, beta/pre-release toggle, last check timestamp, **Check for Updates**, **GitHub Releases**, and inline update banner (`Update Now`, `Skip`, download progress/cancel, retry).
- **System**: Live Bluetooth/connection/protocol/hotkey status grid, monospace diagnostics log viewer (`BT`, `PROTO`, `AUDIO`, `OTA`, `KEY`, `SYS`), **Copy Report**, and **Clear**.

## First-Time macOS Permissions
1. **Bluetooth**: Click **Allow** when prompted (*System Settings → Privacy & Security → Bluetooth*).
2. **Notifications**: Click **Allow** so macOS shows connection, low-battery, and update banners alongside spoken announcements.
3. **Multipoint Note**: Sony headphones permit one active MDR RFCOMM controller at a time. Close Sony Sound Connect briefly if your phone holds the control channel.

## FAQ & Troubleshooting

**Is this an official Sony Sound Connect / Headphones Connect desktop app for Mac?**
No — SonyBar is an independent, free, open-source native macOS menu bar companion built on the Sony MDR V1/V2 RFCOMM protocol and Google Fast Pair Message Stream.

**How do I open SonyBar if macOS Gatekeeper blocks it?**
Because SonyBar is ad-hoc signed rather than notarized with a paid Apple Developer ID, right-click → **Open**, use **System Settings → Privacy & Security → Open Anyway**, or run `xattr -cr /Applications/SonyBar.app`.

**How do I hide the menu bar icon when I'm not using my headphones?**
Open **Settings → General → Menu Bar Icon** and pick **When Headphones Connected** or **When Used as Audio Output**. Relaunching SonyBar from Applications or Spotlight temporarily reveals the icon whenever you want to adjust settings.

**Why can't SonyBar control ANC while Sony Sound Connect is open on my phone?**
Sony headphones only allow one active MDR RFCOMM control connection at a time during multipoint playback. Close Sony Sound Connect on your phone, then click **Retry Link** (or press `⌘R`) in SonyBar.

**Which macOS versions and Macs are supported?**
Apple Silicon Macs (`M1`–`M5`, `arm64`) running **macOS 14 Sonoma**, **macOS 15 Sequoia**, or **macOS 26 Tahoe** (with native Liquid Glass automatically enabled on macOS 26+).

## Build, Package & Release

`./build_dmg.sh` reads the version dynamically from `Resources/Info.plist`, runs Swift Testing unit tests (on full Xcode or Command Line Tools), compiles a Release `arm64` binary, builds `AppIcon.icns`, ad-hoc signs `dist/SonyBar.app`, verifies `codesign --verify --deep --strict`, and emits:
- `dist/SonyBar-<version>-arm64.zip` (OTA update bundle via `ditto`)
- `dist/SonyBar-<version>-arm64.dmg` (or `.pkg` fallback if `hdiutil` is unavailable)
- `dist/SHA256SUMS.txt` (SHA-256 digests with basenames only)
- `dist/SHA256SUMS.txt.sig` (Ed25519 signature via `scripts/ota_sign.swift`, signed when `SONYBAR_OTA_SIGNING_KEY`, `SONYBAR_OTA_SIGNING_KEY_FILE`, or the macOS Keychain entry `com.sonybar.ota.ed25519` is present; enforce with `--require-ota-signature`)

### CI & Automated Releases
`.github/workflows/ci-release.yml` runs on `macos-26`:
- **`ci`** (`push` to `main`, `v*` tags, `pull_request`): lints `Resources/Info.plist`, runs `bash -n build_dmg.sh install.sh`, executes `swift test`, runs `./build_dmg.sh --skip-tests` (signing with `SONYBAR_OTA_SIGNING_KEY`), verifies `SHA256SUMS.txt`, and uploads build artifacts.
- **`release`** (`v*` tag pushes): confirms the tag matches `CFBundleShortVersionString`, downloads the CI artifact, verifies `SHA256SUMS.txt` and `SHA256SUMS.txt.sig` against the pinned public key, and creates/updates the GitHub Release via `gh release` (automatically marking hyphenated tags as `--prerelease`).

## Architecture & Protocol Credits

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full v1.5.5 module layout, protocol safety invariants, stability engineering, and OTA security design.

Built upon community reverse-engineering and official open specifications:
- [andersnsouza/sony-xm6-web](https://github.com/andersnsouza/sony-xm6-web) — WH-1000XM6 V2 RFCOMM opcodes & init handshake
- [marconvcm/sony-device-center](https://github.com/marconvcm/sony-device-center) — Sony MDR V1/V2 framing & opcode safety
- [Google Fast Pair Specifications](https://developers.google.com/nearby/fast-pair/specifications/extensions/messagestream) — Message Stream, Device Information, Device Action (Ring), and Hearable Controls (ANC)

*Independent open-source software. Not affiliated with or endorsed by Sony Corporation or Google LLC.*

## License

[MIT](LICENSE)
