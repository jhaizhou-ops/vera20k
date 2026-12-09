#!/usr/bin/env bash
# Build the UNSIGNED HarmonyOS HAP with DevEco's hvigor (no signing, no device).
#   bash ohos/tools/build_hap.sh
#   BUNDLE=com.example.vera bash ohos/tools/build_hap.sh   # another bundle name
# Stages ohos/app into ohos/build/stage/ and writes the bundle name and the
# Cargo version there, so the tracked AppScope/app.json5 never changes.
# A signing profile names one bundle: build with the bundle it was issued for.
# Needs ohos/app/entry/libs/arm64-v8a/libvera20k_ohos.so (ohos/tools/build_native.sh).
# Output: ohos/build/packages/VERA20k-<bundle>-<commit>-unsigned.hap
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
D="${DEVECO_HOME:-/c/Program Files/Huawei/DevEco Studio}"
bundle="${BUNDLE:-org.vera20k}"
[[ "$bundle" =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]] || { echo "BUNDLE must look like org.example.app" >&2; exit 2; }
[ -f "$here/app/entry/libs/arm64-v8a/libvera20k_ohos.so" ] || { echo "missing libvera20k_ohos.so: run ohos/tools/build_native.sh" >&2; exit 1; }
version="$(sed -n 's/^version = "\(.*\)"/\1/p' "$here/../Cargo.toml" | head -1)"
export DEVECO_SDK_HOME="$D/sdk" JAVA_HOME="$D/jbr" PATH="$D/tools/node:$D/tools/ohpm/bin:$D/jbr/bin:$PATH"

stage="$here/build/stage"
rm -rf "$stage"
mkdir -p "$stage"
( cd "$here/app" && tar --exclude='./entry/build' --exclude='./.hvigor' --exclude='./build' -cf - . ) | ( cd "$stage" && tar -xf - )
sed -i -e "s/\"bundleName\": *\"[^\"]*\"/\"bundleName\": \"$bundle\"/" \
  -e "s/\"versionName\": *\"[^\"]*\"/\"versionName\": \"$version\"/" "$stage/AppScope/app.json5"
grep -q "\"bundleName\": \"$bundle\"" "$stage/AppScope/app.json5"

cd "$stage"
[ -d oh_modules ] && [ -d entry/oh_modules ] || ohpm install --all
"$D/tools/node/node.exe" "$D/tools/hvigor/bin/hvigorw.js" --mode module \
  -p product=default -p module=entry@default -p buildMode=debug assembleHap --no-daemon
hap="$stage/entry/build/default/outputs/default/entry-default-unsigned.hap"
[ -f "$hap" ] || { echo "no hap produced" >&2; exit 1; }
rev="$(git -C "$here" rev-parse --short HEAD)$(git -C "$here/.." diff --quiet HEAD -- . || echo -dirty)"
mkdir -p "$here/build/packages"
dest="$here/build/packages/VERA20k-$bundle-$rev-unsigned.hap"
cp -f "$hap" "$dest"
sha256sum "$dest"
echo "unsigned hap: $dest"
