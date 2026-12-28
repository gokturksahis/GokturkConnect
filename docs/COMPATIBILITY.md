# Compatibility matrix

Target: official Android NectarLink corresponding to pinned 0.1.7 sources.
The developer has tested GokturkConnect on his Android phone. The exact model,
Android version and per-feature scope of that testing aren’t documented.
[PROGRESS](../PROGRESS.md) records a live webcam check. “Implemented” means
code is wired to real core APIs, not a release qualification.

| Area | Implemented | Limits |
|---|---|---|
| Connection | LAN discovery, QR, nearby comparison, reconnect on network recovery and wake, multi-peer picker, opt-in ADB, RTT/path, link test, away mode, relay presets, custom relay and probes | No Bluetooth or USB setup wizard; cross-network use requires Android opt-in |
| Dashboard | Model, battery/charging, cellular type, Wi-Fi bars, media, alerts, ring, flashlight, volume, brightness, DND, ringer, Wi-Fi, Bluetooth and location | Depends on peer events and Android grants |
| Device Chat | Native NectarLink notes, edit own note, delete, search and paging | Sending requires a live peer. Remote edits/deletion are best effort |
| Notifications | Initial sync, posted/removed, dismiss, actions, replies, private macOS alerts | No full native action categories or persistent inbox |
| Messages | Phone threads, SMS compose and reply, group MMS where offered, download parts, send JPEG/PNG up to 900 KiB, stored MessagingStyle threads and replies | Latest 100 SMS entries; up to 500 locally captured messages per app thread; replies require a live notification action |
| Calls | Contacts, log, dial, floating panel, optional actionable notifications, answer/end, silence, mute, speaker, hold and keypad where supported | First 100, first number; audio remains on Android. Native macOS does not expose CallKit CXProvider. |
| Files | File and folder send, receive, drop, progress, cancel, pause/resume, storage navigation and download, Finder NetFS mount, one-way missing-file sync | Core transfer recovery; sync is manual, skips hidden names and existing files, requires hard links; no scheduled two-way sync |
| Photos | Album covers, paginated thumbnail grid, download, opt-in download of newly announced photos | 100 per page; no offline catch-up or deduplication |
| Clipboard | Per-phone opt-in automatic text/PNG send, manual private text send, inbound paste, PNG/JPEG receive, encrypted local history and clear | Only watches while selected and connected. PNG requires no-history support for automatic send. Android automatic copy depends on phone access |
| Screen | H.264/HEVC renderer, PCM, selectable limit up to 120 fps, mouse touch, text and selected keys, per-app windows, screenshot and silent window recording | Phone, codec, power level and display dependent; no verified 120 fps, dynamic resolution or audio mux |
| Webcam | VideoToolbox preview, native CMIO extension, optional OBS output; rear/front, 720p/1080p requested at 30 fps | Preview needs no driver. Native extension activation requires eligible team + macOS approval; not yet validated. OBS advertises 1080p BGRA. WhatsApp call compatibility unverified. Video only |
| Media | Player commands, phone microphone to CAF, URL handoff | No system microphone or media session handoff |
| Remote | Paired phone pointer, keyboard subset and slide shortcuts through Accessibility | No driver, Windows-only actions or universal shortcut mapping |
| Timeline | Persistent per-device history, search, kind filters, 50-entry pages, clipboard restore; recent session events | Only events recorded by the core persist |
| Additional controls | Phone folder creation and rename without replacement, SMS read/unread, mirror keep-awake, screen off and rotation | Storage write and SMS capabilities required; screen off and rotation depend on elevated phone access |
| Interface | Native window, sidebar, menu item, Settings, English/Turkish strings | Technical identifiers and upstream errors may remain English; no formal VoiceOver audit |

## Physical acceptance sequence

Use a fresh Android pairing without importing desktop credentials. Check QR
and nearby rejection, then matching codes. Verify reconnect after sleep,
unpair and ADB with Wi-Fi off. Toggle each Android grant during a session
and check that controls disappear. With two phones, switch peers during a
request. Confirm notification removal, reply, SMS receipt and calls with a
test contact. Compare file hashes after interruption and resume. Check private
clipboard expiration without overwriting newer text. Confirm macOS access
denials, rotation, sound, app-window input, frame pacing, CPU and memory, and
recording termination. Repeat on Intel and in both localizations.
