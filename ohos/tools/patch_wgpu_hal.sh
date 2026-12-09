#!/usr/bin/env bash
# Unpack wgpu-hal 31.0.1 from crates.io into ohos/lib_main/patched/wgpu-hal
# and apply ohos/patches/wgpu-hal-31.0.1-*.patch; ohos/lib_main's
# [patch.crates-io] builds against it.
#
# Huawei's Maleoon Vulkan driver (Pura X, MateBook Fold) crashes in
# vkCreateDescriptorSetLayout for a layout without bindings that still carries
# a VkDescriptorSetLayoutBindingFlagsCreateInfo, which wgpu-core creates while
# requesting the device. The patch leaves out the empty bindings array and the
# flags struct when no binding has flags; Vulkan reads both the same way.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
version=31.0.1
sha256=97ba5a341557bbb85a670e1f710ea500d069013d4add5b23eea7548a3755e2db
dest="$root/ohos/lib_main/patched/wgpu-hal"
stamp="$dest/.vera20k-patched"
patches=("$root"/ohos/patches/wgpu-hal-$version-*.patch)
want="$version $(cat "${patches[@]}" | sha256sum | cut -d' ' -f1)"
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ]; then
  exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
curl -fsSL -o "$work/wgpu-hal.crate" "https://static.crates.io/crates/wgpu-hal/wgpu-hal-$version.crate"
echo "$sha256  $work/wgpu-hal.crate" | sha256sum -c --quiet -
tar -xzf "$work/wgpu-hal.crate" -C "$work"
for patch in "${patches[@]}"; do
  patch -d "$work/wgpu-hal-$version" -p1 --quiet < "$patch"
done
rm -rf "$dest"
mkdir -p "$(dirname "$dest")"
mv "$work/wgpu-hal-$version" "$dest"
echo "$want" > "$stamp"
echo "patched wgpu-hal $version -> $dest"
