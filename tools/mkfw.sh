#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Synthetic stand-ins for the firmware entries in devices.manifest. The real
# blobs are fetched and hash-checked at install. Commands:
#   mkfw.sh files DIR     write the stand-in files
#   mkfw.sh manifest      print the manifest file and optional lines
set -eu
PATH=$PATH:/sbin:/usr/sbin
here=$(cd "$(dirname "$0")" && pwd)
manifest=$here/../firmware/devices.manifest
entries() { awk '$1 == "file" || $1 == "optional" {print $1, $2, $3}' "$manifest"; }

body() { printf 'STAND-IN, NOT FIRMWARE: %s\n' "$1"; i=0; while [ $i -lt 20 ]; do printf '%s %s\n' "$1" "$i"; i=$((i+1)); done; }
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
rows=$(entries)
case ${1:-} in
-h|--help) echo "usage: mkfw.sh files DIR | manifest   (synthetic stand-ins, not firmware)" ;;
files)
	mkdir -p "$2"
	while read -r kind set name; do body "$name" > "$2/$name"; done <<ROWS
$rows
ROWS
	;;
manifest)
	t=$(mktemp -d "${TMPDIR:-/var/tmp}/mkfw.XXXXXX") || exit 1
	trap 'rm -rf "$t"' EXIT
	while read -r kind set name; do
		body "$name" > "$t/f"
		printf '%s %s %s %s %s\n' "$kind" "$set" "$name" "$(wc -c < "$t/f" | tr -d ' ')" "$(sha "$t/f")"
	done <<ROWS
$rows
ROWS
	;;
*) echo "usage: mkfw.sh files DIR | manifest" >&2; exit 2 ;;
esac
