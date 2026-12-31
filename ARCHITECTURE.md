# SonyBar v1.5.5 — Architecture & Protocol Specification

## 1. System Overview

**SonyBar** is a native, zero-dependency macOS 14+ (Apple Silicon `arm64`) menu bar utility compiled with Swift 5.9+. Linked frameworks in `Package.swift`: `AppKit`, `SwiftUI`, `IOBluetooth`, `IOKit`, `CoreAudio`, `AudioToolbox`, `AVFoundation`, `UserNotifications`, `ServiceManagement`, and `Carbon` (plus built-in `Foundation`, `Combine`, and `CryptoKit`).

It runs as an `LSUIElement` agent (no Dock icon), automatically hides its menu bar item when no supported headphones are connected, and implements `applicationShouldHandleReopen` so relaunching SonyBar reveals the menu bar icon immediately.

## 2. Module Layout

```text
SonyBar/
├── .github/workflows/ci-release.yml       # macos-26 CI (lint, test, build, package) & v* GitHub Release
├── Package.swift                          # SwiftPM manifest (macOS 14+, Swift 5.9+, zero external deps)
├── Resources/Info.plist                   # Bundle ID com.sonybar.macos.app, v1.5.5 (build 14)
├── build_dmg.sh                           # Dynamic-version build, codesign, .zip, .dmg/.pkg, SHA256SUMS.txt
├── install.sh                             # Wrapper invoking build_dmg.sh --install
├── scripts/ota_sign.swift                 # Ed25519 signing/verification CLI for SHA256SUMS.txt.sig
├── Sources/SonyBar/
│   ├── SonyBarApp.swift                   # App entry & SonyBarAppDelegate wiring services + StatusBarPopoverController
│   ├── Models/
│   │   ├── AppSettings.swift              # Persisted UserDefaults settings (clamped speechRate, MenuBarVisibility, hideDisconnectedDevices, ETag endpoint)
│   │   ├── SemanticVersion.swift          # Pure Foundation SemVer 2.0.0 parser & overflow-safe ordering
│   │   └── SonyDevice.swift               # Device state, DeviceCapabilities, BatterySource, ControlChannelState, Sony & Pixel Buds classify()
│   ├── Protocol/
│   │   ├── MDRFrameCodec.swift            # Framing, escape validation, frameTooLarge guard, resync recovery
│   │   ├── MDRCommands.swift              # XM6/V2/V1 encoders/parsers (incl. 0x01 protocolInfo), coalescingKey(for:), MDRTXQueue
│   │   └── FastPairProtocol.swift         # Google Fast Pair Message Stream codec & resync validation
│   ├── Services/
│   │   ├── AnnouncementService.swift      # AVSpeechSynthesizer (cached voices) + UNUserNotificationCenter + auth status
│   │   ├── BluetoothManager.swift         # Lifecycle, batched mutations, duplicate-connect guard, async connect/disconnect, LowBatteryEvaluator
│   │   ├── BluetoothManager+RFCOMM.swift  # MonitoringStorage, WriteBufferBox, SDP ordering, capability-gated polling, RFCOMM delegate
│   │   ├── DiagnosticsLogger.swift        # Bounded @MainActor ring buffer & exportReport()
│   │   ├── HotkeyService.swift            # Carbon RegisterEventHotKey manager (⌃⌥N, ⌃⌥S, ⌃⌥B)
│   │   ├── IOKitBatteryReader.swift       # Single-pass off-MainActor IOKit battery lookup
│   │   ├── LaunchAtLoginService.swift     # SMAppService registration, approval state, System Settings link
│   │   ├── SystemAudioService.swift       # Live CoreAudio volume/mute/output listeners, AudioDeviceMatcher (UID MAC first) & routeOutput()
│   │   ├── UpdateService.swift            # OTA lifecycle, retryableRelease, dismissError, persisted ETag endpoint, SessionStorage teardown
│   │   └── UpdateService+Verification.swift # Release DTOs, URL trust, SHA-256 verification, version/anti-downgrade guard, atomic swap script
│   └── Views/
│       ├── StatusBarPopoverController.swift # Native NSStatusItem w/ 3-mode visibility & diffing, NSGlassEffectView (macOS 26+)/NSVisualEffectView fallback, FlippedDocumentView NSScrollView
│       ├── Components/DesignSystem.swift  # SonyBarTheme concentric radii & springs, SonyBarHaptics, .sonyBarGlassButton, TactilePressButtonStyle, AlignedToggleRow, PopoverSegmentedBar
│       ├── DeviceHeaderView.swift         # Elevated hero card, hidden-device menu, active-only earbud BatteryPills, retry & Route Here
│       ├── MenuBarPopoverView.swift       # Clean top-anchored popover layout, active-only device filtering, capability-gated Noise Control, shortcuts
│       ├── NoiseControlView.swift         # 10pt rounded mode tiles, drag-safe Ambient Sound slider & aligned Voice Focus
│       ├── QuickTogglesView.swift         # Capability-gated Sony/Pixel Buds card, alternate output label, Announce on Connect & Now
│       ├── SettingsView.swift             # Inline 4-tab Settings w/ cached voices, notification Allow prompt & compact 24h diagnostics log
│       └── UpdateBannerView.swift         # Soft-tinted OTA banner card w/ Retry & Dismiss actions (.compact / .detailed)
└── Tests/SonyBarTests/
    ├── MDRFrameCodecTests.swift           # Codec escape/overflow/resync, MDRTXQueue, protocolInfo, XM6/V2/V1 safety
    ├── DeviceAndProtocolTests.swift       # Classification, DeviceCapabilities, LowBatteryEvaluator, AudioDeviceMatcher, Fast Pair vectors
    ├── UpdateServiceTests.swift           # SemVer, release JSON parsing, asset ranking, SHA256SUMS, URL trust
    └── ServicesTests.swift                # AppSettings, DiagnosticsLogger, IOKit helpers, spoken names, StatusItemPresentation, MockURLProtocol OTA tests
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

- **Non-Blocking Bluetooth & RFCOMM Writes**: `writeSync` is eliminated. `connect(deviceID:)` uses asynchronous `openConnection(self)` (`connectionComplete(_:status:)`), and `disconnect(deviceID:)` closes the baseband off-MainActor. `writeAsync` copies outbound bytes into a heap-allocated, pinned `WriteBufferBox` keyed by a monotonic `UInt` `refcon` token and releases it in `rfcommChannelWriteComplete`, with stale sweeps (`maxPendingWriteBuffers = 64`, `maxWriteBufferAge = 30.0s`).
- **Duplicate Connect Guard, Batched Mutations & Status-Item Diffing**: `handleBluetoothConnect` ignores re-entrant profile/ACL events when a device is already connected with an open/in-flight channel (plus a `2.0s` debounce). Multi-field updates mutate a local `SonyDevice` copy and assign once via `mutateDevice`, while `StatusBarPopoverController` projects `$devices` into `StatusItemPresentation` with `.removeDuplicates()` and caches template `NSImage` symbols so telemetry updates never trigger unnecessary `NSStatusItem` Auto Layout churn.
- **SDP Discovery, Capability Gating & Bounded Retries**: Active `performSDPQuery(nil)` with exponential backoff (`1.5s → 3.0s → 6.0s`, max 3 attempts) updates `SonyDevice.controlChannelState` (`.disconnected`, `.connecting`, `.ready`, `.retrying(attempt:)`, `.failed(String)`). `refreshPairedDevices` preserves in-flight retries. SDP lookup orders V1/V2 UUIDs to match the device and keeps `protocolVersion`/`modelFamily` coherent. Polling and UI controls are gated by `SonyDevice.capabilities`, and Pixel Buds `isRinging` auto-resets after `30s`.
- **Backpressure & Timeout Recovery**: RX buffers are capped at `16_384` bytes. Outbound queues use `MDRTXQueue` (coalescing rapid setter updates via `MDRCommands.coalescingKey(for:)`, capped at `32` items). `5` consecutive ACK timeouts trigger channel reconnect.
- **Power & Radio Lifecycle**: Monitors `IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON` and `NSWorkspace.willSleepNotification` / `didWakeNotification` (tearing down channels on sleep and resuming `1.5s` after wake). Resets stale telemetry on disconnect and fresh connect.
- **Off-MainActor IOKit Polling**: `IOKitBatteryReader.readAllBatteries(for:)` runs in a detached `.utility` task, releases every `io_object_t` handle immediately, validates `CFNumberGetTypeID()`, scans targeted HID/Bluetooth service classes (`AppleDeviceManagementHIDEventService`, `IOBluetoothDevice`, `IOBluetoothHIDDriver`), and never overrides live `.rfcomm` readings.
- **Live CoreAudio, AVSpeechSynthesizer & Carbon Hotkeys**:
  - `SystemAudioService` registers `AudioObjectAddPropertyListenerBlock` on `kAudioObjectSystemObject` (default output device) and the active device (virtual main volume and mute), reads `kAudioObjectPropertyName` and `kAudioDevicePropertyDeviceUID` via `Unmanaged<CFString>?.takeRetainedValue()`, matches outputs via `AudioDeviceMatcher` (preferring Bluetooth MAC inside UID before exact/whole-phrase name), suppresses slider echo, and detaches previous listeners before reattaching or deallocating.
  - `AnnouncementService` uses `AVSpeechSynthesizer` with cached English voices (`availableVoicesDidChangeNotification`), eliminating macOS 14 deprecation warnings and redundant voice enumeration.
  - `HotkeyService` registers `⌃⌥N`, `⌃⌥S`, `⌃⌥B` (`'SNBR'` / `0x534E4252`, `controlKey | optionKey`) via Carbon Event Manager with unretained `userData` and lock-guarded teardown storage compatible with Swift 5.9 (`@unchecked Sendable`, no `nonisolated(unsafe)`).
- **Diagnostics & Low-Battery Hysteresis**: `DiagnosticsLogger` keeps a bounded `@MainActor` ring buffer (`maxEntries = 200`) across categories `BT`, `PROTO`, `AUDIO`, `OTA`, `KEY`, and `SYS`. Low-battery monitoring uses pure `LowBatteryEvaluator` with `BatteryState.lowestActiveLevel`, suppresses alerts while `isAnyCharging`, and re-arms after `+5%` recovery.

## 5. OTA Updater Security Architecture

- **GitHub Releases API**: `UpdateService` queries `/releases/latest` (stable) or `/releases?per_page=10` (pre-releases enabled), schedules checks 15 s post-launch and every 6 h (throttled to `>= 24 h` since `lastUpdateCheckDate`), sends `If-None-Match` on background checks matching the persisted `lastUpdateETagEndpoint`, tracks `retryableRelease` for Retry/Dismiss recovery, invalidates sessions via `SessionStorage`, handles `304`/`403`/`429`/`404`/offline cleanly, and validates `repositorySlug`.
- **Trusted Host Allowlist**: Every initial request, asset download, checksum fetch, and HTTP redirect (via `TrustedRedirectDelegate` and `UpdateDownloadDelegate`) must use `https://`, port `nil`/`443`, no userinfo, and an exact host match in `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, or `api.github.com`.
- **Mandatory Ed25519 Signature & SHA-256 Verification**: Refuses installation unless both `SHA256SUMS.txt` and its Ed25519 signature (`SHA256SUMS.txt.sig`) are present over trusted HTTPS and pass `CryptoKit.Curve25519.Signing` verification against the pinned `UpdateService.pinnedOTAPublicKeyBase64` public key (inline GitHub asset `digest` cannot bypass signature checks, and is cross-checked if present). Computes the archive digest off-MainActor in 64 KB `autoreleasepool` chunks using `CryptoKit.SHA256`.
- **Bundle, Version & Signature Verification (`.app.zip`)**: Extracts into a unique temporary staging directory via `/usr/bin/ditto -xk`, locates `SonyBar.app` (root or 1 level deep, skipping `__MACOSX`), verifies `Contents/MacOS/SonyBar`, `CFBundleIdentifier == "com.sonybar.macos.app"`, and `CFBundleShortVersionString` via `validateStagedBundleVersion` (must match `release.version` and be `> currentVersion` to prevent downgrades), then runs `/usr/bin/codesign --verify --deep --strict`.
- **Atomic Swap & Rollback**: Checks target directory writability (falling back to revealing staged `SonyBar.app` in Finder if unwritable). Spawns `/bin/sh -c <static script> -- <pid> <stagedApp> <targetApp> <stagingDir>` with zero interpolated paths: waits up to 15 s for exit, moves existing app to `.bak`, moves/copies staged app into place (rolling back `.bak` on failure), deletes `.bak` and staging dir, clears `com.apple.quarantine`, and relaunches via `/usr/bin/open -n`. Skips `NSApp.terminate` under XCTest/non-`.app` execution. `.pkg`/`.dmg` assets are verified, moved safely to Downloads (or temp fallback), and opened via `NSWorkspace.shared.open`.

## 6. Testing & CI/Release Pipeline

- **Unit Tests (`Tests/SonyBarTests/`)**: Written with Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) covering framing/overflow/resync, `MDRTXQueue`, `protocolInfo`, and XM6/V2/V1 invariants (`MDRFrameCodecTests.swift`), Sony & Pixel Buds classification, `DeviceCapabilities`, `LowBatteryEvaluator`, `AudioDeviceMatcher`, and Fast Pair codec vectors (`DeviceAndProtocolTests.swift`), `SemanticVersion`, release JSON parsing, asset priority, `SHA256SUMS.txt`, and URL trust checks (`UpdateServiceTests.swift`), and `AppSettings`, `DiagnosticsLogger`, `IOKitBatteryReader` helpers, `AnnouncementService.friendlySpokenName`, `StatusItemPresentation`, and `MockURLProtocol` OTA ETag/error/version tests (`ServicesTests.swift`).
- **Build Packaging (`build_dmg.sh`)**: Reads `CFBundleShortVersionString` dynamically from `Resources/Info.plist`, runs Swift Testing on Xcode or Command Line Tools (`--skip-tests` and `--require-ota-signature` supported), uses a `mktemp -d` staging dir with `EXIT` cleanup, cleans stale dist artifacts, signs `dist/SonyBar.app`, packages `dist/SonyBar-<version>-arm64.zip` and `.dmg`/`.pkg`, writes basename-only `dist/SHA256SUMS.txt`, and signs/verifies `dist/SHA256SUMS.txt.sig` via `scripts/ota_sign.swift` using `SONYBAR_OTA_SIGNING_KEY`, `SONYBAR_OTA_SIGNING_KEY_FILE`, or the macOS Login Keychain (`com.sonybar.ota.ed25519` / `sonybar-release-signing`).
- **GitHub Actions (`.github/workflows/ci-release.yml`)**: `macos-26` `ci` job (`contents: read`) runs `plutil -lint`, `bash -n`, `swift test`, `./build_dmg.sh --skip-tests` (signing with `secrets.SONYBAR_OTA_SIGNING_KEY`), checksum verification, and uploads artifacts. Tag pushes matching `v*` run the `release` job (`contents: write`), asserting tag == `Info.plist` version, downloading the `ci` artifact, re-verifying `SHA256SUMS.txt` and `SHA256SUMS.txt.sig` against the pinned public key, and publishing assets via `gh release create` / `upload --clobber`.
