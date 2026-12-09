#!/usr/bin/env bash
# Cross-compile libvera20k_ohos.so for HarmonyOS NEXT (arm64) and copy it into
# the ArkTS project's libs folder.
#   bash ohos/tools/build_native.sh [release|dev]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
profile="${1:-release}"

: "${DEVECO_HOME:=C:\\Program Files\\Huawei\\DevEco Studio}"
export OHOS_NATIVE="$DEVECO_HOME\\sdk\\default\\openharmony\\native"
export OHOS_NDK_HOME="$DEVECO_HOME\\sdk\\default\\openharmony"
# The archiver itself, not its .cmd wrapper: cmd.exe cuts a command line at
# 8191 characters, shorter than libwebp-sys's archive of 100-odd objects.
export AR_aarch64_unknown_linux_ohos="$OHOS_NATIVE\\llvm\\bin\\llvm-ar.exe"

bash "$here/patch_wgpu_hal.sh"

cd "$root/ohos/lib_main"
# CARGO_TARGET_DIR may point at another checkout's ohos/lib_main/target to
# reuse its compiled dependencies.
target="${CARGO_TARGET_DIR:-target}"
if [ "$profile" = release ]; then
  cargo build --release
  out="$target/aarch64-unknown-linux-ohos/release"
else
  cargo build
  out="$target/aarch64-unknown-linux-ohos/debug"
fi

libs="$root/ohos/app/entry/libs/arm64-v8a"
mkdir -p "$libs"
cp "$out/libvera20k_ohos.so" "$libs/"
ls -la "$libs/libvera20k_ohos.so"
