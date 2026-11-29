# SonyBar — Architecture & Protocol Specification

## 1. System Overview

**SonyBar** is a native, zero-dependency macOS 14+ (Apple Silicon `arm64`) menu bar utility built with **Swift**, **SwiftUI**, **AppKit**, **IOBluetooth**, **IOKit**, **CoreAudio**, **UserNotifications**, and **ServiceManagement**. It runs as an `LSUIElement` agent (no Dock icon) and automatically hides its status bar icon when no supported headphones are connected.

## 2. Supported Protocols

### Sony MDR Binary Protocol (V2 & V1 over RFCOMM)
- **Protocol V2 UUID** (`WH-1000XM6`, `WF-1000XM6`, `WH-1000XM5`, `WF-1000XM5/XM4`): `956C7B26-D49A-4BA8-B03F-B17D393CB6E2` (init handshake `[0x00, 0x00]` then `[0x06, 0x00]`, ACK-paced outbound queue).
- **Protocol V1 UUID Fallback** (`WH-1000XM4/XM3`, `WF-1000XM3`): `96CC203E-5068-46AD-B32D-E316F5E069BA`.
- **Battery Safety**: Uses `0x22`/`0x23` on V2 and `0x10`/`0x11` on V1 (never sending `0x22` to V1 devices).
- **XM6 Generation (`WH-1000XM6` & `WF-1000XM6`)**: NCASM subtype `0x19` (`[0x68, 0x19, 0x01, enable, asm, nc, level, focus, 0x00]`), Volume (`0xA6`/`0xA8 0x20`), DSEE (`0xE6`/`0xE8 0x01`), and Speak-to-Chat (`0xF6`/`0xF8 0x02` with inverted boolean `0x00=ON`/`0x01=OFF` while preserving mobile-app sensitivity & timeout bytes).

### Google Fast Pair Message Stream (RFCOMM)
- **Service UUID**: `DF21FE2C-2515-4FDB-8886-F12C4D67927C` with active SDP discovery (`performSDPQuery`) and retry.
- **Device Information (`0x03`)**: L/R/Case battery (`0x03`), remaining battery time (`0x04`), active bud components (`0x05`/`0x06`), firmware version (`0x09`), plus macOS `IOKit` fallback.
- **Hearable Controls (`0x08`)**: ANC / Transparency / Off (`0x11`/`0x12`/`0x13`).
- **Device Action (`0x04`)**: Ring Left / Right / Both / Stop (`0x01`).
