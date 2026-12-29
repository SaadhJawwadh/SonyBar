# SonyBar v1.5.4 — Architecture & Protocol Specification

## 1. System Overview

**SonyBar** is a native, zero-dependency macOS 14+ (Apple Silicon `arm64`) menu bar utility compiled with Swift 5.9+. Linked frameworks in `Package.swift`: `AppKit`, `SwiftUI`, `IOBluetooth`, `IOKit`, `CoreAudio`, `AudioToolbox`, `AVFoundation`, `UserNotifications`, `ServiceManagement`, and `Carbon` (plus built-in `Foundation`, `Combine`, and `CryptoKit`).

It runs as an `LSUIElement` agent (no Dock icon), automatically hides its menu bar item when no supported headphones are connected, and implements `applicationShouldHandleReopen` so relaunching SonyBar reveals the menu bar icon immediately.

## 2. Module Layout

```text
SonyBar/
├── .github/workflows/ci-release.yml       # macos-15 CI (lint, test, build, package) & v* GitHub Release
├── Package.swift                          # SwiftPM manifest (macOS 14+, Swift 5.9+, zero external deps)
├── Resources/Info.plist                   # Bundle ID com.sonybar.macos.app, v1.5.4 (build 13)
├── build_dmg.sh                           # Dynamic-version build, codesign, .zip, .dmg/.pkg, SHA256SUMS.txt
├── install.sh                             # Wrapper invoking build_dmg.sh --install
├── Sources/SonyBar/
│   ├── SonyBarApp.swift                   # App entry & SonyBarAppDelegate wiring services + StatusBarPopoverController
│   ├── Models/
│   │   ├── AppSettings.swift              # Persisted UserDefaults settings, MenuBarDisplayStyle, OnConnectModePreference
│   │   ├── SemanticVersion.swift          # Pure Foundation SemVer 2.0.0 parser & overflow-safe ordering
│   │   └── SonyDevice.swift               # Device state, BatterySource, ControlChannelState, Sony & Pixel Buds classify()
│   ├── Protocol/
│   │   ├── MDRFrameCodec.swift            # Framing, escape validation, frameTooLarge guard, resync recovery
│   │   ├── MDRCommands.swift              # XM6/V2/V1 encoders/parsers & TX coalescingKey(for:)
│   │   └── FastPairProtocol.swift         # Google Fast Pair Message Stream codec & resync validation
│   ├── Services/
│   │   ├── AnnouncementService.swift      # NSSpeechSynthesizer + UNUserNotificationCenter + auth status
│   │   ├── BluetoothManager.swift         # RFCOMM writeAsync, SDP discovery/fallback, retries, sleep/wake, polling
│   │   ├── DiagnosticsLogger.swift        # Bounded @MainActor ring buffer & exportReport()
│   │   ├── HotkeyService.swift            # Carbon RegisterEventHotKey manager (⌃⌥N, ⌃⌥S, ⌃⌥B)
│   │   ├── IOKitBatteryReader.swift       # Single-pass off-MainActor IOKit battery lookup
│   │   ├── LaunchAtLoginService.swift     # SMAppService registration, approval state, System Settings link
│   │   ├── SystemAudioService.swift       # Live CoreAudio volume/mute/output listeners & routeOutput()
│   │   └── UpdateService.swift            # GitHub Releases OTA updater (ETag, SHA-256, codesign, atomic swap)
│   └── Views/
│       ├── StatusBarPopoverController.swift # Native NSStatusItem, right-click menu & top-anchored 16pt frosted NSPanel
│       ├── Components/DesignSystem.swift  # SonyBarTheme (348pt/16pt), SonyBarCard prominence, AlignedToggleRow, PopoverSegmentedBar
│       ├── DeviceHeaderView.swift         # Elevated hero card, switcher pills, BatteryPill w/ fill bar, retry & Route Here
│       ├── MenuBarPopoverView.swift       # Borderless frosted header/footer chrome, inline Settings toggle, shortcuts
│       ├── NoiseControlView.swift         # 10pt rounded mode tiles, drag-safe Ambient Sound slider & aligned Voice Focus
│       ├── QuickTogglesView.swift         # Sony/Pixel Buds card with flush-right switches, Announce on Connect & Now
│       ├── SettingsView.swift             # Inline 4-tab Settings w/ PopoverSegmentedBar & compact 24h diagnostics log
│       └── UpdateBannerView.swift         # Soft-tinted OTA banner card (.compact popover / .detailed Settings disclosure)
└── Tests/SonyBarTests/
    ├── MDRFrameCodecTests.swift           # Codec escape/overflow/resync, coalescingKey, XM6/V2/V1 safety
    ├── DeviceAndProtocolTests.swift       # Sony & Pixel Buds classification, BatteryState, defaults, Fast Pair vectors
    └── UpdateServiceTests.swift           # SemVer, release JSON parsing, asset ranking, SHA256SUMS, URL trust
```

## 3. Protocol Safety Invariants

### Sony MDR Binary Protocol (V2 & V1 over RFCOMM)
- **Service UUIDs**: V2 `956C7B26-D49A-4BA8-B03F-B17D393CB6E2` (init handshake `[0x00, 0x00]` then `[0x06, 0x00]`, ACK-paced TX queue); V1 fallback `96CC203E-5068-46AD-B32D-E316F5E069BA`.
- **Framing & Resync (`MDRFrameCodec`)**: Rejects escaped bytes outside `0x2C...0x2E` (preventing `UInt8` overflow), enforces `maxPayloadLength = 65_536` (`.frameTooLarge`), and discards truncated prefixes up to the last unescaped `0x3E` before `0x3C` while preserving legitimate escaped `0x3D 0x2E` sequences.
- **Battery Opcode Safety**: Sends `0x22`/`0x23` only on V2 and `0x10`/`0x11` on V1 (never `0x22` to V1 devices).
- **XM6 Generation (`WH-1000XM6`, `WF-1000XM6`)**:
  - Uses NCASM subtype `0x19` (`[0x68, 0x19, 0x01, enable, asm, nc, level, focus, 0x00]`); V2 standard uses `0x17`; V1 uses `0x02` (with off-mode `ambientLevel` clamped `1...20`).
  - **Speak-to-Chat inverted boolean**: `0x00 = ON`, `0x01 = OFF` (`0xF6`/`0xF8 0x02`).
  - **`previewMode` guard**: `speakToChatSensitivity` defaults to `0x01` (never `0x00`, which activates XM6 preview mode), and outbound toggles preserve sensitivity and timeout bytes read from the headset.
- **Non-Destructive Connect Default**: `AppSettings.onConnectModePreference` defaults to `.keepCurrent`, issuing strictly `GET` queries on connect. Optional setters only run when explicitly selected by the user (with a 400 ms delay on Pixel Buds so `notifyANCState` populates toggles first).

### Google Fast Pair Message Stream (RFCOMM)
- **Service UUID**: `DF21FE2C-2515-4FDB-8886-F12C4D67927C`.
- **Resync Hardening (`FastPairProtocol.extractPackets`)**: Validates message groups `(0x01...0x0A)` or `0xFF` and payload length `<= 2048`; invalid headers drop one byte to resync cleanly instead of stalling.
- **Capabilities**: Device Information (`0x03`: L/R/Case battery, remaining time, active buds, firmware), Hearable Controls (`0x08`: ANC/Transparency/Off), Device Action (`0x04`: Ring L/R/Both/Stop).

### Renamed Headphone Detection (SDP Fallback)
- `BluetoothManager` classifies paired/connected devices via `SonyDevice.classify(deviceName:)` (specific names matched before generic family prefixes), and falls back to SDP UUID discovery for `MDRFrameCodec.serviceUUIDv2`, `serviceUUIDv1`, and `FastPairProtocol.serviceUUID` so renamed headphones remain controllable (inferring form factor from name and Bluetooth device major/minor classes).

## 4. Stability & Concurrency Architecture

- **Non-Blocking RFCOMM Writes**: `writeSync` is eliminated. `writeAsync` copies outbound bytes into a heap-allocated, pinned `WriteBufferBox` keyed by a monotonic `UInt` `refcon` token and releases it in `rfcommChannelWriteComplete`, with stale sweeps (`maxPendingWriteBuffers = 64`, `maxWriteBufferAge = 30.0s`).
- **SDP Discovery & Bounded Retries**: Active `performSDPQuery(nil)` with exponential backoff (`1.5s → 3.0s → 6.0s`, max 3 attempts) updates `SonyDevice.controlChannelState` (`.disconnected`, `.connecting`, `.ready`, `.retrying(attempt:)`, `.failed(String)`). Sony RFCOMM channel `9` fallback is attempted only after attempt 1.
- **Backpressure & Timeout Recovery**: RX buffers are capped at `16_384` bytes. Outbound queues coalesce rapid setter updates via `MDRCommands.coalescingKey(for:)` (combining command ID + subtype for `.ncasmSet`, `.volumeSet`, `.eqSet`, `.dseeSet`, `.speakToChatSet`) and are capped at `32` items. `5` consecutive ACK timeouts trigger channel reconnect.
- **Power & Radio Lifecycle**: Monitors `IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON` and `NSWorkspace.willSleepNotification` / `didWakeNotification` (tearing down channels on sleep and resuming `1.5s` after wake). Resets stale telemetry on disconnect and fresh connect.
- **Off-MainActor IOKit Polling**: `IOKitBatteryReader.readAllBatteries(for:)` runs in a detached `.utility` task, releases every `io_object_t` handle immediately, validates `CFNumberGetTypeID()`, scans targeted HID/Bluetooth service classes (`AppleDeviceManagementHIDEventService`, `IOBluetoothDevice`, `IOBluetoothHIDDriver`), and never overrides live `.rfcomm` readings.
- **Live CoreAudio & Carbon Hotkeys**:
  - `SystemAudioService` registers `AudioObjectAddPropertyListenerBlock` on `kAudioObjectSystemObject` (default output device) and the active device (virtual main volume and mute), reads `kAudioObjectPropertyName` via `Unmanaged<CFString>?.takeRetainedValue()`, suppresses slider echo, and detaches previous listeners before reattaching or deallocating.
  - `HotkeyService` registers `⌃⌥N`, `⌃⌥S`, `⌃⌥B` (`'SNBR'` / `0x534E4252`, `controlKey | optionKey`) via Carbon Event Manager with unretained `userData` and lock-guarded teardown storage compatible with Swift 5.9 (`@unchecked Sendable`, no `nonisolated(unsafe)`).
- **Diagnostics & Low-Battery Hysteresis**: `DiagnosticsLogger` keeps a bounded `@MainActor` ring buffer (`maxEntries = 200`) across categories `BT`, `PROTO`, `AUDIO`, `OTA`, `KEY`, and `SYS`. Low-battery monitoring uses `BatteryState.lowestActiveLevel`, suppresses alerts while `isAnyCharging`, and re-arms after `+5%` recovery.

## 5. OTA Updater Security Architecture

- **GitHub Releases API**: `UpdateService` queries `/releases/latest` (stable) or `/releases?per_page=10` (pre-releases enabled), schedules checks 15 s post-launch and every 6 h (throttled to `>= 24 h` since `lastUpdateCheckDate`), sends `If-None-Match` only on background checks matching the same endpoint URL, handles `304`/`403`/`429`/`404`/offline cleanly, and validates `repositorySlug`.
- **Trusted Host Allowlist**: Every initial request, asset download, checksum fetch, and HTTP redirect (via `TrustedRedirectDelegate` and `UpdateDownloadDelegate`) must use `https://`, port `nil`/`443`, no userinfo, and an exact host match in `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, or `api.github.com`.
- **Mandatory SHA-256 Verification**: Refuses installation unless either GitHub's asset `digest` (`sha256:...`) or a trusted checksum asset (`<asset>.sha256`, `SHA256SUMS.txt`, etc.) is present. Computes the digest off-MainActor in 64 KB `autoreleasepool` chunks using `CryptoKit.SHA256`.
- **Bundle & Signature Verification (`.app.zip`)**: Extracts into a unique temporary staging directory via `/usr/bin/ditto -xk`, locates `SonyBar.app` (root or 1 level deep, skipping `__MACOSX`), verifies `Contents/MacOS/SonyBar` and `CFBundleIdentifier == "com.sonybar.macos.app"`, and runs `/usr/bin/codesign --verify --deep --strict`.
- **Atomic Swap & Rollback**: Checks target directory writability (falling back to revealing staged `SonyBar.app` in Finder if unwritable). Spawns `/bin/sh -c <static script> -- <pid> <stagedApp> <targetApp> <stagingDir>` with zero interpolated paths: waits up to 15 s for exit, moves existing app to `.bak`, moves/copies staged app into place (rolling back `.bak` on failure), deletes `.bak` and staging dir, clears `com.apple.quarantine`, and relaunches via `/usr/bin/open -n`. Skips `NSApp.terminate` under XCTest/non-`.app` execution. `.pkg`/`.dmg` assets are verified, moved safely to Downloads (or temp fallback), and opened via `NSWorkspace.shared.open`.

## 6. Testing & CI/Release Pipeline

- **Unit Tests (`Tests/SonyBarTests/`)**: Written with Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) covering framing/overflow/resync and XM6/V2/V1 invariants (`MDRFrameCodecTests.swift`), Sony & Pixel Buds classification and Fast Pair codec vectors (`DeviceAndProtocolTests.swift`), and `SemanticVersion`, release JSON parsing, asset priority, `SHA256SUMS.txt`, and URL trust checks (`UpdateServiceTests.swift`).
- **Build Packaging (`build_dmg.sh`)**: Reads `CFBundleShortVersionString` dynamically from `Resources/Info.plist`, cleans stale dist artifacts, signs `dist/SonyBar.app`, packages `dist/SonyBar-<version>-arm64.zip` and `.dmg`/`.pkg`, and writes basename-only `dist/SHA256SUMS.txt`.
- **GitHub Actions (`.github/workflows/ci-release.yml`)**: `macos-15` `ci` job (`contents: read`) runs `plutil -lint`, `bash -n`, `swift test`, `swift build -c release --arch arm64`, `./build_dmg.sh`, checksum verification, and uploads artifacts. Tag pushes matching `v*` run the `release` job (`contents: write`), asserting tag == `Info.plist` version before publishing assets via `gh release create` / `upload --clobber`.
