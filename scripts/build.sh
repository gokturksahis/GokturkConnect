#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodebuild -quiet -project GokturkConnect.xcodeproj -scheme GokturkConnect \
  -configuration "${CONFIGURATION:-Debug}" -derivedDataPath "$PWD/build" \
  -destination 'generic/platform=macOS' "ARCHS=${ARCHS:-$(uname -m)}" ONLY_ACTIVE_ARCH=NO "$@"
