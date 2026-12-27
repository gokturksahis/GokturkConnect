# GokturkConnect

Independent native macOS client for the official NectarLink Android app.
**Development build.** Göktürk, the developer, has tested GokturkConnect on
his Android phone. The exact model, Android version and per-feature scope
of that testing aren’t documented. Automated integration tests use two local
NectarLink nodes. See [PROGRESS](PROGRESS.md)
and the [compatibility matrix](docs/COMPATIBILITY.md).

## License and attribution

The combined application is **[GPL-3.0-or-later](GPL-3.0-or-later.txt)**.
The Finder adapter incorporates NectarLink desktop code. The NectarLink
core libraries and original MPL bridge files retain their [MPL-2.0](LICENSE)
terms. See [third-party notices](THIRD_PARTY.md) for the source, changes
and scope of upstream permissions. This project is not endorsed by NectarLink.

## Use

1. Build locally, or mount your locally generated `build/GokturkConnect.dmg`
   and drag the app to Applications. Requires macOS 14 or later.
2. Open GokturkConnect and allow local network access. The first pairing
   code appears automatically and lasts five minutes. For another phone,
   use **Add Device**.
   Open the Android app's device pairing screen on the same LAN. Scan the QR
   with NectarLink, or select a nearby device and compare both codes. Only
   confirm when they match. The QR itself is a temporary pairing secret.
3. Choose the phone in the sidebar. **Home → Manage Access** shows what is
   available and lets you request supported permissions from Android.
   Settings (⌘,) controls reconnection,
   notification alerts, USB and individual phone permissions. Android also
   controls access; grant the applicable permission on the phone. Storage
   browsing is off by default. Files arrive in `~/Downloads/GokturkConnect`.
4. For USB, install Google's platform-tools, enable USB debugging, run
   `adb start-server`, authorize the Mac on Android, turn on USB in Settings
   and relaunch. The existing core uses ADB forwarding and authenticates the
   session. No modified APK, root or custom certificate is needed.
5. For screen viewing, approve Android's screen sharing request. Audio depends
   on the source app. App windows require Elevated. Screenshots require 14.4+;
   recording the mirror window requires 15+ and Screen Recording permission.
   Remote control requires macOS Accessibility access, restart, then explicit
   per-phone opt-in. Notification Center alerts are opt-in and omit message bodies.

The app remains in the menu bar when the window closes. Quit there or with ⌘Q.
Quit before replacing builds. Ad hoc signatures may prompt for Keychain access
again after recompilation. Do not delete a Keychain item to fix access errors.

**Finder:** In Files, use Open in Finder. Grant storage access in NectarLink
and enable storage for that phone on the Mac. This is the phone's live
storage, not a copy: editing, moving and deleting files affect the phone.
Use Eject when finished. No macFUSE or Finder extension is needed.

**Remote connection:** Pair on the same network first. Enable Settings →
Remote Connection → Connect over the internet on the Mac and Settings →
Connection → Connect over mobile data in Android NectarLink. Allow Android
unrestricted battery use for background reconnection. Use Relay Servers to
test, change or add relays. Data stays encrypted; relays can see endpoint IPs.
Storage over a relay requires separate access on both sides.

**Webcam:** Requires the installed, enabled OBS Studio camera extension on
macOS. Open Webcam, select rear/front and 720p/1080p, start and accept the
request in Android NectarLink. Choose **OBS Virtual Camera** in the video
app. Keep the Webcam page open (minimizing is fine). Change lens or resolution
while streaming; the header shows the format reported by Android.
Do not run OBS's own virtual camera output simultaneously.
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

## GitHub Actions

The **macOS** workflow runs on pushes to `main`, pull requests and manual
dispatch. It uses hosted `macos-26`, `/Applications/Xcode.app` and the
Rust version in `rust-toolchain.toml`. It prepares the pinned upstream tree
before fetching locked dependencies, runs `scripts/test.sh` (local test
nodes, Debug build and synthetic Swift fixtures), then checks a universal
Release build for both architecture slices, ad hoc signing and plist syntax.
The optional Finder mount and OBS camera tests are disabled.

CI has read-only repository access and does not package or upload binaries
or create releases. A passing build does not validate source completeness
or dependency license coverage.

## Distribution

Treat the DMG as a local build. Its `Source/` snapshot is incomplete:
it omits the Xcode project, upstream `CHANGELOG.md` required by the core
build script and the test fixture. Before sharing binaries (including CI
artifacts), provide the complete matching Corresponding Source, build
instructions and applicable dependency notices.

The local build uses ad hoc signing. Developer ID distribution needs an Apple
Developer account, stable bundle identifiers, hardened runtime, signing the
embedded library and app, notarization and stapling. Downloaded ad hoc builds
may be blocked by Gatekeeper. No system camera, virtual audio driver or Finder
extension is installed. A Core Media I/O camera extension requires appropriate
signing, system-extension installation entitlement and user approval; the
pinned camera feature also has a platform constraint. This is a non-sandboxed
desktop build. No analytics, advertising or new cloud service.

[Architecture](docs/ARCHITECTURE.md) · [Third-party notices](THIRD_PARTY.md)
