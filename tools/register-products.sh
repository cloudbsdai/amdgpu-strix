#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# One ordered registration for all product outputs. Publish only after validation.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
vendor=$here/../firmware/amd
out=${1:?usage: register-products.sh OUTPUT_DIRECTORY [REFRESHED_MANIFEST]}
work=$(mktemp -d "$out/register.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$vendor/families.header" "$work/families.seed"
cp "$vendor/devices.header" "$work/devices.manifest"
cp "$vendor/tunables.header" "$work/tunables.table"
: > "$work/files"
register() {
	product=$vendor/$1
	cat "$product/family" >> "$work/families.seed"
	grep -q ' status recognized ' "$product/family" && return
	id=$(awk '$1=="id" {print $2}' "$product/family")
	grep -Fxq "  id $id" "$product/device" || { echo "$1: device differs from family" >&2; exit 1; }
	grep -q "^first $1 " "$product/tunables"
	cat "$product/device" >> "$work/devices.manifest"
	cat "$product/tunables" >> "$work/tunables.table"
	cat "$product/firmware" >> "$work/files"
}
while read -r name; do register "$name"; done < "$vendor/products"
cat "$vendor/runtime" >> "$work/tunables.table"
echo >> "$work/devices.manifest"
cat "$work/files" >> "$work/devices.manifest"
if [ -n "${2:-}" ]; then
	cp "$2" "$work/devices.manifest"
	sed '/^chip /,$d' "$2" > "$work/header"
	while read -r name; do
		[ -f "$vendor/$name/firmware" ] || continue
		grep -E "^(file|optional) $name " "$2" > "$work/$name.pins"
	done < "$vendor/products"
fi
STRIX_DEVICE_MANIFEST=$work/devices.manifest sh "$here/gen-families.sh" \
    --seed "$work/families.seed" --pci-ids "${STRIX_TEST_PCI_IDS:-/usr/local/share/hwdata/pci.ids}" --out "$work/families.table"
"$here/gpufw" --vendor amd --package strix-amdgpu \
    --install-dir amdgpu convert "$work/devices.manifest" > "$work/gpufw-manifest.json"
if [ -n "${2:-}" ]; then
	cp "$work/header" "$vendor/devices.header"
	for pins in "$work"/*.pins; do
		name=${pins##*/}
		cp "$pins" "$vendor/${name%.pins}/firmware"
	done
fi
for file in families.seed families.table devices.manifest tunables.table gpufw-manifest.json; do
	mv "$work/$file" "$out/$file"
done
