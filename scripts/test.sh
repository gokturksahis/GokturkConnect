#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
bash scripts/prepare.sh
cargo test --locked -q
products="$PWD/build/Build/Products/Debug"
bash scripts/build.sh
MACOSX_DEPLOYMENT_TARGET=14.0 xcrun swiftc -swift-version 6 -parse-as-library -import-objc-header Bridge/Gokturk.h \
  App/Video.swift App/CameraOutput.swift App/Client.swift App/Remote.swift App/Inbox.swift App/Calls.swift Tests/Media.swift Tests/InboxTests.swift -L "$products" -lgokturk \
  -Xlinker -rpath -Xlinker "$products" -o build/MediaTests
build/MediaTests
