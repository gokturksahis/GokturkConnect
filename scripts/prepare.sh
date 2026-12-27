#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=$(cat upstream.rev)
if [[ ! -e upstream ]]; then
    git init -q upstream
    git -C upstream remote add origin https://github.com/thtbee/nectarlink
    git -C upstream fetch --depth=1 origin "$rev"
    git -C upstream checkout -q --detach FETCH_HEAD
fi
[[ $(git -C upstream rev-parse HEAD) == "$rev" ]] || { echo "Wrong upstream revision"; exit 1; }
# Give the macOS wrapping key its own Keychain item. Only change the exact pinned file.
file=core/nectarlink-core/src/identity.rs
if git -C upstream diff --quiet HEAD -- "$file"; then
    sed -i '' 's/"app.nectarlink.identity"/"local.gokturkconnect.identity"/' "upstream/$file"
fi
git -C upstream show "HEAD:$file" | sed 's/"app.nectarlink.identity"/"local.gokturkconnect.identity"/' | cmp - "upstream/$file"
git -C upstream diff --exit-code HEAD -- . ":!$file"
