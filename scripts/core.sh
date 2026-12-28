#!/bin/bash
set -euo pipefail
cd "$SRCROOT"
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
bash scripts/prepare.sh
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
toolchain=""
if [[ -f rust-toolchain.toml ]]; then
    toolchain=$(sed -n 's/^channel[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' rust-toolchain.toml | head -n 1)
fi
toolchain_bin=""
if [[ -n "$toolchain" ]]; then
    export RUSTUP_TOOLCHAIN="$toolchain"
    rustc_bin=$(rustup which --toolchain "$toolchain" rustc)
    toolchain_bin=$(dirname "$rustc_bin")
    export RUSTC="$rustc_bin"
    export PATH="$toolchain_bin:$PATH"
fi
run_cargo() {
    if [[ -n "$toolchain_bin" ]]; then
        "$toolchain_bin/cargo" "$@"
    else
        cargo "$@"
    fi
}
mode=debug
if [[ "$CONFIGURATION" == Release ]]; then mode=release; fi
libs=()
triples=()
for arch in $ARCHS; do
    target="${arch/arm64/aarch64}-apple-darwin"
    triples+=("$target")
    args=()
    prefix=target
    if [[ "$arch" != "$(uname -m)" ]]; then
        if [[ -n "$toolchain" ]]; then
            rustup target add --toolchain "$toolchain" "$target"
        else
            rustup target add "$target"
        fi
        args+=(--target "$target")
        prefix=target/$target
    fi
    if [[ "$mode" == release ]]; then args+=(--release); fi
    run_cargo build --locked ${args[@]+"${args[@]}"}
    libs+=("$prefix/$mode/libgokturk.dylib")
done
out="$BUILT_PRODUCTS_DIR/libgokturk.dylib"
lipo -create "${libs[@]}" -output "$out"
install_name_tool -id @rpath/libgokturk.dylib "$out"
mkdir -p "$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
cp "$out" "$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/"
codesign --force -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/libgokturk.dylib"
python3 scripts/notices.py "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Licenses" "${triples[@]}"
