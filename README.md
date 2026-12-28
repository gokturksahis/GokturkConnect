# GokturkConnect

Connect your Android phone to your Mac with the official NectarLink Android app.
Browse phone files in Finder, reply to messages, sync your clipboard and mirror
your phone’s screen.

**macOS 14 or later · Apple Silicon and Intel**

[Download](https://github.com/gokturksahis/GokturkConnect/releases/latest) · [Features and compatibility](docs/COMPATIBILITY.md)

## Get started

1. Open the DMG, drag GokturkConnect to Applications and allow local network access.
2. Connect both devices to the same network. In NectarLink on Android, scan the
   QR code on your Mac. It expires after five minutes. For nearby pairing,
   confirm only if the codes match on both devices.
3. Select your phone in the sidebar. Open **Home → Manage Access** to enable
   features and approve any permission requests on your phone.

Use **Add Device** to pair another phone. Open **Settings** (⌘,) to manage
reconnection, notifications and USB. Closing the window leaves the app in
the menu bar. Press ⌘Q to quit.

## Features

**USB:** Install Google's platform-tools, enable USB debugging and run
`adb start-server`. Authorize the Mac on Android, turn on USB in Settings
and relaunch GokturkConnect.

**Screen mirroring:** Approve Android's screen sharing request. Audio depends
on the source app. App windows require Elevated access. Screenshots require
macOS 14.4 or later. Recording requires macOS 15 or later and Screen Recording
permission.

**Remote control:** Grant Accessibility access in macOS, restart GokturkConnect
and enable remote control for your phone.

**Finder:** Received files go to `~/Downloads/GokturkConnect`. To browse the
phone directly, choose **Files → Open in Finder**. Grant storage access in NectarLink
and enable storage for that phone on the Mac. This is the phone's live
storage, not a copy: editing, moving and deleting files affect the phone.
Enable **Mount as a network drive when connected** to mount this phone silently
under `~/GokturkConnect Drives` on future connections. Eject keeps it offline until the next connection or
manual open. No macFUSE or Finder extension is needed.

**Remote connection:** Pair on the same network first. Enable Settings →
Remote Connection → Connect over the internet on the Mac and Settings →
Connection → Connect over mobile data in Android NectarLink. Allow Android
unrestricted battery use for background reconnection. Use Relay Servers to
test, change or add relays. Data stays encrypted; relays can see endpoint IPs.
Storage over a relay requires separate access on both sides.

**Webcam:** Select rear/front and 720p/1080p, start and accept the request
in Android NectarLink. Preview works without extra software. Keep the Webcam
page open (minimizing is fine). Change lens or resolution while streaming;
the header shows the format reported by Android.

For standalone **Gokturk Camera**, build with an Apple Developer Program team
that supports System Extensions (Personal Teams do not). The command below
allows Xcode to register identifiers and create profiles in your team:

```sh
ARCHS='arm64 x86_64' bash scripts/package.sh CAMERA_SIGNING=TEAM \
  CODE_SIGN_STYLE=Automatic 'CODE_SIGN_IDENTITY=Apple Development' \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID -allowProvisioningUpdates
```

The signed host uses `app.gokturk.connect` and the local build keeps
`local.gokturkconnect.mac` and its preferences. Install the signed app in
`/Applications`, open Webcam → Install Gokturk Camera, approve in System Settings
and reopen the app. Select Gokturk Camera in your video app after streaming starts.
If the native camera isn't installed, an existing OBS camera extension can be
selected explicitly. Start the stream before selecting OBS Virtual Camera in
the call menu. Do not run OBS's own output simultaneously.
The video stays local to the Mac and the paired phone until another app
uses the camera. Audio is selected separately in the video app.

**Device Chat:** Send notes directly to the paired phone in NectarLink.
Control-click a message to copy, edit your own note, or delete a note.
Timeline searches the core's local history for the selected device, even
when it is offline.

**Chats & Calls:** Search conversations, switch to Calls or Contacts, or
use ⌘N for a new text. Return sends; Shift-Return inserts a line break.
The phone button dials on Android. The number’s **…** menu offers separate
Mac handoffs for Messages, calling and Contacts. App conversations use
NectarLink's local history of shared Android notifications. Dismissing a
notification leaves the conversation readable; replying needs a current
reply action. This does not import earlier messages from third-party apps.

**Clipboard:** Turn on **Automatically sync from Mac** for each phone you
want to use. Only the selected, connected phone receives new text and
supported PNGs. Items marked concealed or transient are skipped. Android
automatic copying also requires support and access in NectarLink.

**Reconnection:** Keep **Reconnect automatically** enabled in Settings.
The Mac signals network recovery and wake to NectarLink's reconnect loop.

**File behavior:** Files → Open a phone folder → Copy missing files to Mac
adds visible files to your chosen directory without replacing or deleting
existing items. Choose a dedicated folder on a volume supporting hard links.
The operation is manual and limited to 10,000 entries and 32 levels. Photo
auto-download applies only to new events while connected. Neither feature
provides a complete backup. Recording the phone microphone saves a CAF file
in Downloads/GokturkConnect after the phone authorizes streaming.

## Build

Install full Xcode with the macOS SDK (Swift 6, macOS 15+ SDK), launch it to
complete setup, install rustup, Git, CMake and Python 3. The build defaults
to `/Applications/Xcode.app`; export `DEVELOPER_DIR` for another location.
No paid membership needed. First build needs network access for Git, rustup
and Cargo. The Xcode project is checked in. From a clean checkout the build
runs `scripts/prepare.sh` to fetch the exact NectarLink commit in `upstream.rev`
and apply the Keychain service-name change. Keep `upstream/`, `target/`,
`build/` and local logs out of version control.

```sh
bash scripts/build.sh
open build/Build/Products/Debug/GokturkConnect.app
bash scripts/test.sh
CONFIGURATION=Release bash scripts/build.sh
ARCHS="arm64 x86_64" bash scripts/package.sh
```

Or open `GokturkConnect.xcodeproj` and run the shared scheme. For a native-only
DMG omit `ARCHS`. Regenerate the project after changing file membership with
`xcodegen generate` (2.49.1). Don't run concurrent builds in the same checkout.
Source pins: `upstream.rev`, `rust-toolchain.toml`, `Cargo.lock` and the
upstream mDNS patch. This pins sources, not identical Xcode, SDK, signature
or disk image bytes. Run `bash scripts/prepare.sh` before direct Cargo commands.

## Releases

For a release, prepend `## 0.3.0 (3)` (replace with the next version and
build number) and Markdown change bullets to `version.txt`. Keep older entries.
`python3 scripts/version.py` validates the history. The build scripts use
the top entry for the app and camera extension. Push to `main` or run the
workflow manually on `main`. After verification, a separate job with write
access publishes the new `vX.Y.Z` tag, notes, universal DMG and SHA-256 file.
Existing tags are skipped. Pull requests only run the read-only checks.

Verify the download with `shasum -a 256 -c GokturkConnect-vX.Y.Z-universal.dmg.sha256`
from the directory containing both files. Matching project sources are available
from the release tag. The DMG contains a `Source` folder with the build inputs
and pinned upstream modules; the app includes dependency notices.

Releases are ad hoc signed and not notarized, so Gatekeeper may block them.
Quit before updating. macOS may ask for Keychain access again after an update.

## License

GokturkConnect is an independent macOS client licensed under the
[GNU General Public License v3.0 or later](LICENSE).

[Architecture](docs/ARCHITECTURE.md) · [Third-party notices](THIRD_PARTY.md)
