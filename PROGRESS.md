# GokturkConnect — development status

## Compatibility baseline

NectarLink 0.1.7, `6425a54c0014c6e5017d29ef2dd0d6e848f65038`.
The only tracked change in the local upstream checkout is the macOS Keychain
service name. Android, the wire protocol, pairing, trust and cryptographic
implementations are unchanged. `scripts/prepare.sh` checks this on builds.
No Qt dependencies or Android service proxy.

## Implemented

### Versioned releases — 0.2.0 (2)

`version.txt` supplies release notes and both bundle versions to scripted
builds. `AGENTS.md` documents version bumps. Main-branch builds publish
new tags from the tested SHA with the universal DMG and SHA-256 sidecar.
Local checks passed: `scripts/test.sh`, version history validation, simulated
new/existing-tag and PR conditions, workflow shell syntax and universal
signature, architecture and plist checks. Universal `scripts/package.sh`
completed and the DMG checksum verified. The project license link now
points to the GPL text; MPL remains a component notice.

GitHub Actions run 52311274416 passed the Rust tests and synthetic Swift
checks, then failed in the universal Release build: the Intel runner reported
the aarch64 target installed but `cargo` could not find `core`. Diagnosis in
run 52321108985 showed PATH resolving `rustc`/`cargo` to Homebrew Rust 1.98.0
at `/usr/local/bin`, not the pinned rustup toolchain 1.100.0 whose sysroot
contains the aarch64 standard library. The workflow now derives the channel
from `rust-toolchain.toml`, installs both targets, verifies their standard
libraries, and exports `RUSTUP_TOOLCHAIN`, `RUSTC` and the toolchain bin
directory. `scripts/core.sh` resolves the pinned toolchain with
`rustup which --toolchain`, sets `RUSTC`, prepends its bin directory to PATH
and runs that `cargo`. The debug build in run 52322085129 compiled with the
pinned toolchain until its 20-minute job timeout. After the change,
`bash scripts/test.sh` passed (23 Rust tests and all synthetic Swift tests),
universal `ARCHS='arm64 x86_64' scripts/package.sh` produced a DMG with
universal app, engine and camera extension slices, signature/plist checks
passed and `hdiutil verify` passed. GitHub Actions run 52327905426 then
passed both the native job (Rust tests, synthetic Swift tests, universal
Release build, signature/arch/plist verification and packaging) and the
publish job. Release `v0.2.0` was created from commit `793b32b` with
`GokturkConnect-v0.2.0-universal.dmg` and its SHA-256 sidecar.

### Standalone camera extension removed — 2026-12-28

Removed the `GokturkCamera` system-extension target, `Camera/` sources,
signing entitlements, host system-extension entitlement and install UI. Webcam
preview and optional OBS Virtual Camera output remain; README, compatibility
and architecture docs no longer describe a bundled virtual camera. Bumped
`version.txt` to `0.3.0 (3)`. Local validation passed: `bash scripts/test.sh`
(23 Rust tests and all synthetic Swift tests), clean universal
`ARCHS='arm64 x86_64' scripts/package.sh` produced universal app and engine
slices without `Library/SystemExtensions`, signature and plist checks passed
and `hdiutil verify` passed. CI/release for `0.3.0` pending.

Files now remembers automatic mounting per phone. Manual eject lasts until
the next connection. Added a driver-free preview, native Core Media I/O
source/sink target, activation UI and team-signing path. The local Personal
Team was rejected by Xcode for System Extension provisioning. Activation and
a real video call using Gokturk Camera remain unverified.

WhatsApp listed OBS but the user reported black/frozen video. AVFoundation
reported a fixed 1920×1080 BGRA format, unlike the phone's NV12 frames.
The optional OBS path now uses a bounded IOSurface pool and VideoToolbox
conversion to the advertised format. A real WhatsApp call still needs retesting.
`TEST_OBS_CAMERA=1` passed: a CMIO reader started after publishing received
at least 20 distinct timestamps with the red fixture at 1920×1080 BGRA.
`TEST_FINDER_MOUNT=1` passed the 23 Rust tests, including NetFS mount/eject.

Live phone follow-up: NetAuthSysAgent denied the Application Support mount
point (TCC, EPERM). Moved mounts to `~/GokturkConnect Drives` and surfaced
NetFS status. Rebuilt, verified the universal DMG and installed the app.
With automatic mounting enabled, the paired phone mounted on launch and
listed 37 root entries. A unique temporary text file in Download was
written, closed, read back and removed via WebDAV. No separate Android-side
durability check. The isolated NetFS test passed after macOS connection
approval (two attempts timed out waiting for it); normal test suite passed.

### Finder and away mode

Adapted the pinned upstream macOS loopback WebDAV server and NetFS mount
to this app's Node, permission changes, Finder eject and shutdown. Added
persisted away mode, route status, per-device relay file access, server
selection, custom relays and probes. The DMG includes the app source,
build scripts, upstream storage sources and GPL notices.
`TEST_FINDER_MOUNT=1 bash scripts/test.sh` passed 23 Rust tests and Swift
checks: a real macOS mount listed a fixture folder over two paired local
nodes and ejected; tested custom relay add/remove with Internet mode off.
Rebuilt and verified the universal DMG and installed signature. Separate
Internet connections still need live verification. See live storage check above.

### Landscape mirroring

Superseding the automatic window resize below: the window now stays fixed.
Landscape defaults to aspect fill and portrait to aspect fit. The toolbar
toggles these modes separately for each orientation. Touch coordinates
account for center cropping. Universal Release build and strings lint passed.

Video format changes now resize the mirror window on orientation changes.
Added Fit to Screen. An isolated AppKit window test with simulated portrait
and landscape dimensions expanded from 350×652 to 1539×725 and restored
the original size. Automated tests passed; installed the universal Release.

### Live camera controls

The webcam pickers stay enabled and changes are coalesced into an updated
webcam request on the same OBS output. The live header reflects the lens
and dimensions from Android's stream config. Tests and universal packaging
passed; installed and verified the Release signature. The previous live
720p check did not cover switching between cameras.

### Phone webcam via OBS Virtual Camera

Added the upstream webcam sink, independent frame routing, VideoToolbox
decoding, preview and CoreMediaIO output to the installed OBS virtual
camera. The opt-in `TEST_OBS_CAMERA=1 bash scripts/test.sh` fixture passed.
Installed the universal Release build, verified its signature and the DMG.
With the paired Android phone streaming, the app reported a decoded frame
accepted by the sink. A separate CoreMediaIO reader received 38 frames
with distinct timestamps at 1280×720 from the OBS source. No video saved.
Front lens, 1080p, individual conferencing apps and sustained fps untested.

### NectarLink desktop comparison (0.1.7)

Compared the pinned desktop chat, timeline, phone controls, storage and
mirroring implementations with the Mac client. Added direct device notes,
editing/deletion, per-device timeline search and paging, ringer/DND/radio
controls, mirror display options, non-replacing rename and folder creation,
and SMS read/unread actions. The two-node test exercised note delivery both
ways, local edit/search/delete and timeline ordering. Swift and Rust checks
passed; installed the universal Release app and verified signature and DMG.
Live Android permissions, controls and remote edit/delete propagation
remain unverified.

### Clipboard, stored conversations and network recovery

Added opt-in, per-phone Mac pasteboard sync with remote-origin and private
markers excluded. NWPathMonitor and wake events trigger core network recovery.
The unified inbox reads the core's stored chat threads and messages, supports
local read state and active thread replies, and retains drafts on link loss.
Two local nodes exercised the network change hook and automatic clipboard
delivery. Tested real core chat storage, stale response isolation, draft
retention and pasteboard filtering. Physical Wi-Fi loss, sleep/wake and live
Android chat replies still require device testing.

### Apps discoverability

Connected phones now have an Apps sidebar entry even when separate windows
are locked. It explains the requirement and offers supported access requests
or full-screen mirroring. Only eligible devices request the app list.
Rebuilt and installed the universal app; signature and DMG checksum passed.

### Direct screen mirroring

Home and sidebar now open the same per-phone mirror window directly.
Frame rate, maximum dimension and supported phone audio are in Settings.
Verified the universal Release build, DMG checksum, Turkish strings and
installed signature. Android capture approval remains phone-controlled.

### Native macOS call controls

Added an AppKit floating panel, menu bar call indicator, optional actionable
notifications and caller-name privacy setting. The panel uses the Android
call ID, photo and state, with controls gated by the phone. CallKit's
CXProvider and CXCallController are unavailable for native macOS. Audio
remains on Android. Swift call transition and permission tests, existing
tests, universal Release build, DMG checksum and signature verification passed.
Real incoming calls and notification actions still need live verification.

### Android app icons

The bridge now passes the phone's app and notification icons and chat avatars.
The searchable app grid, mirrored window toolbar, notifications, chat badges
and menu bar use these images where supplied. Icon decoding runs off the main
actor. Tested reuse across notification updates and isolation between devices
and packages. Rebuilt the universal DMG and installed the signed Release app.
Actual icon coverage depends on the phone and its permissions.

### Sidebar selection fix

Reproduced a stuck Notifications page on the installed app. The sidebar now
binds directly to optional `Page` state, uses matching row identifiers and
tags, and keeps the device picker outside the selectable list. Rebuilt the
universal Release app and DMG, verified the signature, installed and launched.
With a paired device, macOS Accessibility reported the Chats & Calls title
with row 3 selected and Screen Mirroring with row 6 selected. This checks
navigation only, not the phone features behind those pages.

### Everyday-use revision

The universal Release app was installed in `~/Applications/GokturkConnect.app`
and opened. Verified its ad hoc signature, loaded Rust library, open state
database and UDP/mDNS sockets. The first window now starts QR pairing directly;
manual comparison, expiration recovery and adding another phone remain available.
The sidebar follows the negotiated feature set, Home provides shortcuts and file
drop, and Manage Access can ask the phone for permissions. Reconnect uses the
core's live refresh operation. Device IDs are no longer shown, and diagnostics
are under Settings. Added photo album covers, paged thumbnails and a folder
browser with file sizes. Swift and Rust tests passed; rebuilt and verified DMG.

### Chats & Calls revision

Replaced the SMS and call forms with one native split view. Chats merge
Android texts and active app conversations by time, with search, sender
photos, inline replies, attachments and per-conversation drafts. Calls and
Contacts share the same pane with a dial pad and links to chat. Number menus
use the Mac's `sms:` and `tel:` handlers and Contacts vCard import. These
are user-initiated handoffs, not a sync into Apple's databases.

Independent request slots reject stale responses; activity is observed by
property so transfer progress need not refresh the inbox. The Swift tests
passed for thread merging, message ordering, stale responses, failed-send
draft retention and number validation. Verified this Mac resolves `sms:` to
Messages and `tel:` to MacInCallService. No messages or calls were placed.
Rebuilt and verified both architectures and the DMG after the revision.

### Other features

* Xcode project, native SwiftUI/AppKit client and menu bar, original icon,
  Settings, English and Turkish resources. Device and feature state from
  real Rust Node events and commands.
* QR/nearby pairing, reconnect and permission settings, USB option, multiple
  devices, status, diagnostics, notifications, SMS/MMS, notification-based
  chat, contacts, call actions, media, controls, URLs and session timeline.
* File and directory transfer, storage browser, opt-in one-way missing-file
  copy, albums/thumbnails and live photo downloads. Pasteboard integration
  and optional encrypted history.
* Mirror/app windows, video and PCM path, input, screenshot and macOS 15+
  window recording. Microphone recording to file, opt-in remote input.
* Locked Cargo build, Swift C importer, Xcode build phase, ad hoc signing,
  universal DMG script, third-party notices, CI definition.

## Local build and verification — 2026-12-22

| Check | Result |
|---|---|
| Upstream `nectarlink-ffi --features bindgen` feasibility build | Passed. Chose direct desktop bridge after constructor review |
| Rust 1.100.0 locked build / formatting | Passed |
| Debug app, Apple Silicon, Xcode 27.3 | Built, launched and created private state, Keychain-protected identity and database |
| Rust tests | 3 passed: mirror request validation, folder path filtering, C ABI integration |
| Integration details | Two real local Nodes with isolated test credentials. QR URI join, online snapshot, negotiated Find Phone and remote ring, folder containing a 1,100,000-byte file compared byte-for-byte, private clipboard callback, disabling file permission, unpair, matching six-digit challenge and confirmation, shutdown |
| Swift media test | Mixed three/four-byte Annex B delimiters, empty NAL handling, upstream red H.264 fixture decoded to 32×32 pixel buffer by AVFoundation with a window attached |
| Localization | `plutil` lint passed; full bilingual UI review pending |
| Universal packaging | Final development build contains arm64 and x86_64 slices for both app and Rust library. Ad hoc signature, bundled icon reference and DMG checksum verified. Artifact: `build/GokturkConnect.dmg` |
| CI | Workflow authored, no hosted run |

## Outstanding and known limitations

* No Intel runtime, thermal, latency, 120 FPS or
  accessibility certification. HEVC and permission-dependent paths need hardware.
* No call audio routing, verified standalone virtual camera activation,
  virtual system mic, scheduled two-way sync, complete photo archive,
  adaptive display tuning or media handoff. Browser
  pagination, error recovery, richer mappings and grouped message history
  need work. Recording captures a window without sound. No Finder extension.
* Local Xcode reports CoreDevice/simulator plug-in version warnings; macOS
  builds complete. Standalone Swift testing on SDK 27 reports AVFoundation
  deprecations for APIs retained for macOS 14. No notarization. Apple
  distribution and extension requirements are described in the README.
