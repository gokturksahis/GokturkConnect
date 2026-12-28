#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
metadata=$(python3 scripts/version.py)
read -r version build <<< "$metadata"
xcodebuild -quiet -project GokturkConnect.xcodeproj -scheme GokturkConnect \
  -configuration "${CONFIGURATION:-Debug}" -derivedDataPath "$PWD/build" \
  -destination 'generic/platform=macOS' "ARCHS=${ARCHS:-$(uname -m)}" ONLY_ACTIVE_ARCH=NO \
  "MARKETING_VERSION=$version" "CURRENT_PROJECT_VERSION=$build" "$@"
