# Architecture

## Camera publishing

VideoToolbox decodes phone H.264 to IOSurface-backed NV12 for local preview.
The host can also enqueue these buffers to the dedicated CMIO sink. The
sandboxed `Camera/` system extension accepts the host signing identifier,
drains only while the sink runs, timestamps frames on the host clock and
scales for the source client's requested 720p or 1080p mode. It has no phone
credentials or network transport. Optional OBS output instead converts to
the fixed 1080p BGRA format before enqueueing.

## Upstream findings

Read paths below relative to `upstream/` after `bash scripts/prepare.sh`.
`docs/architecture/core-api.md` is an early draft. The implementation in
`core/nectarlink-core/src/{node,config,events,identity,features}` is authoritative.
`docs/protocol/v0.md` describes discovery, the envelope, hello, pairing and
unpairing. `core/nectarlink-protocol` owns the capabilities, messages and
framing. `docs/SECURITY-REVIEW.md` describes trust boundaries including local
peers, device storage and the separate LocalSend surface. Android configures
features from its permissions, app variant and power level; notification access,
contacts, SMS, phone, storage and capture permissions are independent. Neither
the Mac nor the bridge grants them. See `docs/architecture/capabilities.md`.

`desktop/app/src/core_host.rs` starts a Node and feeds events into desktop
state. Its platform code under `src/mac` includes clipboard, input, H.264,
audio, storage and virtual camera support; the app's build script, bridge
and UI depend on Qt. Only the standalone Rust macOS WebDAV, server and
NetFS mount modules are linked from the desktop code. `nectarlink-ffi` builds
with UniFFI but its constructor sets `pair_other_devices_only`, provides a
phone USB listener, accepts a foreign key protector and has a large Android
platform callback surface. Instead `Bridge/` instantiates the desktop core
directly, with a small set of macOS platform hooks. `nectarlink-adb` already
provides server tracking and port forwarding to the core.

## Boundaries

* Swift sends in-process JSON commands via a C ABI imported by the Swift
  compiler from `Bridge/Gokturk.h`. Finder mounts use a loopback-only WebDAV
  listener with random per-mount credentials for NetFS, delegating phone
  operations to the same Node. C strings and video/audio buffers are borrowed during callbacks
  only. The app copies them before returning. Rust owns a Tokio runtime, one
  Node and an event subscriber. It delegates transport, mDNS, QR construction,
  numeric comparison, QUIC/TLS, trust, permissions, reconnect and file
  streaming to upstream. Away mode is opt-in. The core remains responsible for
  its own default behavior, including any pre-existing service listeners.
* The macOS Keychain protector seals local key material. The build verifies
  the upstream commit and changes only the macOS Keychain service identifier,
  not the key format or algorithms. Application Support/GokturkConnect holds
  the sealed identity and database; do not assume every SQLite field is
  encrypted. Integration tests use `PlainKeyProtector` in temporary directories
  under `cfg(test)` only. No pairing URLs, clipboard text or SMS are logged by
  the bridge. A user can enable upstream encrypted clipboard history.
* The app consumes an AsyncStream on the main actor. Requests are tagged by
  peer and browser request ID. Snapshots rebuild from `paired_devices`,
  `capabilities` and `device_toggles`; reconnect and policy changes are events.
  Only available/partial features unlock controls. Specific suboperations
  additionally use peer offers or player action lists. Storage and file APIs
  pass paths, not payloads. The app does not mount a filesystem.
* Mirroring bypasses JSON for encoded frames. Serial queues split Annex B
  units, build H.264/HEVC Core Media descriptions, and enqueue compressed
  samples for AVFoundation's display renderer. VideoToolbox determines HEVC
  hardware availability. Frame slots bound backlog; dropped video requests
  a keyframe. PCM playback uses AVAudioEngine. ScreenCaptureKit records only
  the selected app window. Input is serialized to preserve pointer order.
* Native NavigationSplitView, toolbar, Settings, MenuBarExtra and system
  controls inherit platform appearance, including system glass where supplied
  by macOS. The app has no embedded browser or Qt runtime.

## Gaps

The desktop Hub's full missed-event replay, persistent timeline, scheduled
backup and folder sync are not ported. On broadcast lag only the device
snapshot is rebuilt. The Swift event buffer is not bounded. The app does
not implement every upstream Platform hook. Some upstream base capabilities
are unconditional, so APK-side presentation also needs a device audit.
