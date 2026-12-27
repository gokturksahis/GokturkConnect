#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION=Release bash scripts/build.sh
stage=$(mktemp -d "$PWD/build/image.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app=GokturkConnect.app
ditto "build/Build/Products/Release/$app" "$stage/$app"
codesign --verify --deep --strict "$stage/$app"
ln -s /Applications "$stage/Applications"
mkdir "$stage/Source"
cp -R App Bridge Tests scripts project.yml rust-toolchain.toml README.md Cargo.toml Cargo.lock LICENSE THIRD_PARTY.md upstream.rev "$stage/Source/"
tar -czf "$stage/Source/NectarLink.tar.gz" upstream/{LICENSE,LICENSES,Cargo.toml,Cargo.lock,core/nectarlink-{core,protocol,adb},desktop/app/src/mac/storage,third_party/iroh-mdns-address-lookup}
hdiutil create -ov -volname GokturkConnect -srcfolder "$stage" -format UDZO build/GokturkConnect.dmg
hdiutil verify build/GokturkConnect.dmg
