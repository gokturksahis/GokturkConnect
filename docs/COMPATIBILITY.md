# Features and compatibility

GokturkConnect uses NectarLink 0.1.7. Available features depend on your
phone and the permissions you grant in NectarLink.

| Area | Features | Limits |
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
| Screen | H.264/HEVC renderer, PCM, selectable limit up to 120 fps, mouse touch, text and selected keys, per-app windows, screenshot and silent window recording | Actual frame rate depends on the phone, codec, power mode and display. Recording has no audio. |
| Webcam | Front and rear camera, 720p or 1080p preview, optional OBS output | Preview needs no driver. Gokturk Camera requires a signed extension and macOS approval. OBS outputs 1080p BGRA. WhatsApp may show a black or frozen image. Video only. |
| Media | Player commands, phone microphone to CAF, URL handoff | No system microphone or media session handoff |
| Remote | Paired phone pointer, keyboard subset and slide shortcuts through Accessibility | No driver, Windows-only actions or universal shortcut mapping |
| Timeline | Persistent per-device history, search, kind filters, 50-entry pages, clipboard restore; recent session events | Only events recorded by the core persist |
| Additional controls | Phone folder creation and rename without replacement, SMS read/unread, mirror keep-awake, screen off and rotation | Storage write and SMS capabilities required; screen off and rotation depend on elevated phone access |
| Interface | Native window, sidebar, menu bar, Settings, English and Turkish | Some technical identifiers and upstream errors remain in English. |
