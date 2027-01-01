# Eywa! – powered by Matrix

Native **SwiftUI Multiplatform** Matrix client for **macOS** and **iOS**, built directly on [`matrix-rust-sdk`](https://github.com/matrix-org/matrix-rust-sdk) (Apache-2.0) and tailored for [`eywa.chat`](https://eywa.chat).

## Why a Native Client?

- **True native macOS & iOS UI** in SwiftUI (`NavigationSplitView`, native media playback, inline videos & animated GIFs, native menus & shortcuts) — no Mac Catalyst / UIKit-on-Mac quirks.
- **Relaxed E2EE UX for Eywa:** Designed to work cleanly with Eywa Guard and `mautrix-whatsapp` bridged messages without blocking unverified-device warnings or confusing red question-mark badges (strict verification mode optional).
- **Powered by `matrix-rust-sdk`:** Sliding Sync, E2EE, Cross-Signing, Key Backup, Media Cache, Threads, Reactions, and local full-text search straight from the official Rust SDK.

## Roadmap

### Phase 1 — Core / MVP
- [x] Login (`matrix.eywa.chat` default + custom homeserver, password & OIDC as needed) + Keychain/SQLite session persistence
- [x] Room list (Sliding Sync, unread counts, search/filter, DMs & rooms, invites)
- [x] Timeline (text, Markdown/HTML, inline images, **inline videos & animated GIFs**, replies, edits, redaction, reactions, read receipts, typing indicators, pagination)
- [x] Media sending & native fullscreen viewer (`SwiftUI` + `AVKit`)
- [x] E2EE & optional verification (no blocking warnings for Eywa Guard / `mautrix-whatsapp` bridge)

### Phase 2 — Everyday Features
- [x] Threads
- [x] Voice messages (recording + Ogg/Opus playback + waveform)
- [x] Push notifications (APNs + Notification Service Extension for iOS & macOS via `push.eywa.chat` / Sygnal)
- [x] Room management (create rooms, invite/manage members, room details, name/avatar)
- [x] Local full-text search (`matrix-sdk-search` index + in-chat search)
- [x] Mention pills (`@user`, `#room`) & Polls

### Phase 3 — Fun & Eywa Extras
- [x] GIF search & send (kid-safe Giphy/Tenor search + `fi.mau.gif` MP4/GIF sending) + built-in Eywa Sticker Pack
- [x] Eywa-specific integrations (`eywa://login` Deep-Link & QR-Code onboarding coordinated with `eywa.chat`)

## Setup

1. Build `MatrixRustSDK` locally for macOS + iOS:
   ```bash
   ./Tools/build-matrix-sdk.sh --macos-only   # fast start for macOS
   # or ./Tools/build-matrix-sdk.sh           # macOS + iOS + iOS Simulator
   ```
2. Copy signing config:
   ```bash
   cp LocalSigning/override.yml.example LocalSigning/override.yml
   ```
   Fill in your Apple Developer `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER`.
3. Generate the Xcode project:
   ```bash
   xcodegen
   open Eywa.xcodeproj
   ```
