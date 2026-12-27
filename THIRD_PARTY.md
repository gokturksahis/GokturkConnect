# Third-party notices

GokturkConnect is an independent client. NectarLink is the name of the
compatible Android product, not a sponsorship or endorsement.

* [NectarLink](https://github.com/thtbee/nectarlink/tree/6425a54c0014c6e5017d29ef2dd0d6e848f65038)
  0.1.7, Copyright (C) 2026 The NectarLink contributors.
  [License map](https://github.com/thtbee/nectarlink/blob/6425a54c0014c6e5017d29ef2dd0d6e848f65038/LICENSE);
  the name and logo are subject to the upstream trademark policy.
* Core:
  `nectarlink-core`, `nectarlink-protocol`, `nectarlink-adb` under Mozilla
  Public License 2.0. See `upstream.rev` and `scripts/prepare.sh` for source
  and the local macOS Keychain service-name substitution in `identity.rs`.
* `Bridge/finder.rs` adapts the desktop storage integration (`mod.rs`) for
  on-demand use by this bridge. It compiles `server.rs`, `webdav.rs`,
  `mount.rs` and (tests only) `tests.rs` directly from the pinned
  `desktop/app/src/mac/storage/` directory. This adaptation and the combined
  application are [GPL-3.0-or-later](GPL-3.0-or-later.txt), without warranty.
  The [upstream additional permission](APP-STORE-EXCEPTION.md) is reproduced
  for NectarLink's covered code; no extension to other code is implied.
  Modification notice (2026-12-27): Finder integration and Keychain change
  as described above; the upstream storage modules are used unmodified.
* `iroh-mdns-address-lookup` 0.6.1 by the n0 team, patched by NectarLink:
  MIT OR Apache-2.0. See `third_party/iroh-mdns-address-lookup/` in the pin
  for `NECTARLINK.md`, `LICENSE-MIT` and `LICENSE-APACHE`.
* [Protocol and architecture references](https://github.com/thtbee/nectarlink/tree/6425a54c0014c6e5017d29ef2dd0d6e848f65038/docs):
  NectarLink contributors, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  The synthetic `desktop/app/src/mac/testdata/red-32x32.annexb` test fixture
  is [CC0-1.0](https://creativecommons.org/publicdomain/zero/1.0/).

The build collects available top-level dependency notices and package metadata into
`Contents/Resources/Licenses`. Apple frameworks are supplied by macOS.
See `LICENSE` for the MPL-2.0 text for the original bridge files.
