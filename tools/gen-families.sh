#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Generate firmware/families.table from pci.ids, pinned Mesa AMD tables (MIT)
# and the linux-firmware basename list. The Mesa tables are read as data.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
PCI=/usr/local/share/hwdata/pci.ids
MESA=${STRIX_MESA_DIR:-}
SEED=$here/../firmware/families.seed
FW=$here/../firmware/amdgpu-fwnames.txt
OUT=$here/../firmware/families.table
AMD_VENDOR=1002
USAGE_ERROR=2
MESA_TABLE=src/amd/common
MESA_FILES='amd_family.h amd_family.c amdgpu_devices.c'

usage() {
	echo 'usage: gen-families.sh --mesa DIR [--pci-ids FILE] [--seed FILE] [--fwnames FILE] [--out FILE]'
	echo 'The Mesa checkout can also be set with STRIX_MESA_DIR. Exit 1 for invalid data, 2 for usage.'
}
die() { printf '%s\n' "gen-families: $1" >&2; exit "${2:-1}"; }
while [ $# -gt 0 ]; do
	case $1 in
	-h|--help) usage; exit 0 ;;
	--pci-ids|--mesa|--seed|--fwnames|--out) [ -n "${2:-}" ] || die "$1 needs a value" "$USAGE_ERROR" ;;
	*) die "unknown option $1 (see --help)" "$USAGE_ERROR" ;;
	esac
	case $1 in
	--pci-ids) PCI=$2 ;;
	--mesa) MESA=$2 ;;
	--seed) SEED=$2 ;;
	--fwnames) FW=$2 ;;
	--out) OUT=$2 ;;
	esac
	shift 2
done
[ ! -d "$OUT" ] || die "$OUT is a directory; --out names the file to write" "$USAGE_ERROR"
[ -n "$MESA" ] || die "set --mesa DIR or STRIX_MESA_DIR (see --help)" "$USAGE_ERROR"
for f in "$PCI" "$SEED" "$FW"; do
	[ -r "$f" ] || die "cannot read $f" "$USAGE_ERROR"
done

pcivers=$(sed -n 's/^#[[:space:]]*Version:[[:space:]]*//p' "$PCI" | sed -n 1p)
[ -n "$pcivers" ] || die "no Version line in $PCI"
if command -v sha256 >/dev/null 2>&1; then
	pcisha=$(sha256 -q "$PCI")
else
	pcisha=$(sha256sum < "$PCI"); pcisha=${pcisha%% *}
fi
mesarev=$(sed -n 's/^# mesa-revision //p' "$SEED")
mesahead=$(git -C "$MESA" rev-parse HEAD 2>/dev/null) || die "$MESA is not a git checkout"
[ "$mesahead" = "$mesarev" ] || die "Mesa HEAD $mesahead differs from seed pin ${mesarev:-(missing)}"
tmp=$(mktemp -d "$OUT.XXXXXX") || die "cannot create temporary output for $OUT"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
for f in $MESA_FILES; do
	path=$MESA_TABLE/$f
	git -C "$MESA" show "$mesarev:$path" > "$tmp/$f" || die "Mesa revision has no $path"
	cmp -s "$tmp/$f" "$MESA/$path" || die "Mesa $path differs from $mesarev"
done
fwrev=$(sed -n 's/^# linux-firmware-revision //p' "$FW" | sed -n 1p)
[ -n "$fwrev" ] || die "no linux-firmware-revision line in $FW"
fwcount=$(awk 'NF && $1 !~ /^#/ {count++} END {print count+0}' "$FW")

pci_name() {
	awk -v vendor="$AMD_VENDOR" -v dev="$1" '
		/^[0-9a-f]{4}  / { in_vendor = ($1 == vendor) }
		in_vendor && /^\t[^\t]/ && $1 == dev { $1 = ""; sub(/^ +/, ""); print; exit }
	' "$PCI"
}
mesa_gfx() {
	awk -v symbol="$1:" '
		$1 == "case" && $2 == symbol { found = 1 }
		found && $1 == "return" && $2 ~ /^"gfx/ { gsub(/[";]/, "", $2); print $2; exit }
	' "$tmp/amd_family.c"
}
mesa_device() { # PCI ID: the named chip and the packed GC discovery version
	awk -v dev="0x$1," '
		/^   \{$/ { chip = gc = ""; gfx = 0 }
		$1 == ".radeon_family" { chip = $3; sub(/,$/, "", chip) }
		$1 == ".hw_ip_gfx" { gfx = 1 }
		gfx && $1 == ".ip_discovery_version" { gc = tolower($3); sub(/,$/, "", gc) }
		gfx && $1 == "}," { gfx = 0 }
		$1 == ".device_id" && tolower($3) == dev { print chip, gc; exit }
	' "$tmp/amdgpu_devices.c"
}
check_basis() {
	device=$(mesa_device "$dev")
	case $basis in
	mesa-device-table)
		gc_hex=$(printf '%s\n' "$gc" | awk -F. 'NF == 3 {printf "0x%x%02x%02x", $1, $2, $3}')
		[ -n "$sym" ] && [ -n "$gc_hex" ] && [ "$device" = "$sym $gc_hex" ] ||
			die "$id: Mesa device table has ${device:-no entry}; seed needs $sym for GC $gc"
		;;
	inferred)
		[ -z "$device" ] || die "$id: Mesa device table names $device; check the seed instead of inferring it"
		pinned=$(awk -v id="$id" '$1=="chip" {match_id=0} $1=="id" && $2==id {match_id=1}
		    match_id && $1=="ip" {for(i=2;i<=NF;i++) if ($i ~ /^gc=/) print substr($i,4)}' "${STRIX_DEVICE_MANIFEST:-$here/../firmware/devices.manifest}")
		[ -z "$pinned" ] || [ "$gc" = "$pinned" ] || die "$id: manifest GC $pinned differs from $gc"
		printf '%s\n' "gen-families: $id $chip: inferred PCI/chip association (no Mesa device table entry)" >&2
		;;
	*) die "$id: bad basis $basis" ;;
	esac
}

write_row() {
	[ "$chip_key $status_key $gc_key $basis_key" = 'chip status gc basis' ] ||
		die "malformed seed line for $id"
	case $status in supported|test|recognized) ;; *) die "$id: bad status $status" ;; esac
	dev=${id#*:}
	[ "${id%:*}" = "$AMD_VENDOR" ] || die "$id: only vendor $AMD_VENDOR belongs in this table"
	name=$(pci_name "$dev")
	[ -n "$name" ] || die "$id is not in pci.ids $pcivers under vendor $AMD_VENDOR"

	sym=; gfx=
	case $rest in
	'') ;;
	'mesa '*)
		sym=${rest#mesa }
		awk -v symbol="$sym," '$1 == symbol {found = 1} END {exit !found}' "$tmp/amd_family.h" ||
			die "$id: Mesa has no $sym"
		gfx=$(mesa_gfx "$sym")
		[ -n "$gfx" ] || die "$id: Mesa has no gfx target for $sym"
		;;
	*) die "$id: malformed Mesa symbol field" ;;
	esac
	check_basis
	if [ "$gc" != unknown ]; then
		stem=gc_$(printf '%s' "$gc" | tr . _)
		grep -Fxq "${stem}_pfp.bin" "$FW" || die "$id: the firmware tree has no ${stem}_pfp.bin"
	fi
	printf 'id %s chip %s status %s gc %s basis %s gfx %s name %s\n' "$id" "$chip" "$status" "$gc" "$basis" "${gfx:--}" "$name"
}

{
	printf '%s\n' '# families.table: AMD display devices known to the package, generated by tools/gen-families.sh.'
	printf '%s\n' '# The GC column is hardware IP; gfx is the Mesa compiler target. Use runtime IP discovery after PCI matching.'
	printf 'source pci.ids %s sha256 %s\n' "$pcivers" "$pcisha"
	printf 'source mesa-amd-tables %s files src/amd/common/amd_family.h,amd_family.c,amdgpu_devices.c licence MIT\n' "$mesarev"
	printf 'source linux-firmware %s names %s file firmware/amdgpu-fwnames.txt\n' "$fwrev" "$fwcount"
	while read -r key id chip_key chip status_key status gc_key gc basis_key basis rest; do
		[ "$key" = id ] || continue
		write_row
	done < "$SEED"
} > "$tmp/families.table"
chmod 644 "$tmp/families.table"
mv -f "$tmp/families.table" "$OUT"
[ -f "$OUT" ] && [ ! -d "$OUT" ] || die "$OUT is not there after the write"
printf 'gen-families: wrote %s (%s IDs)\n' "$OUT" "$(grep -c '^id ' "$OUT")"
