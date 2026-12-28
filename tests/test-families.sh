#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Check the actual pinned Mesa tables and recorded hwdata input when available.
set -eu
SRC=$(cd "$(dirname "$0")/.." && pwd)
mesa=${STRIX_MESA_DIR:-}
pci=${STRIX_TEST_PCI_IDS:-/usr/local/share/hwdata/pci.ids}
if [ -z "$mesa" ]; then
	echo 'skipped: set STRIX_MESA_DIR to the Mesa checkout pinned in families.seed'
	exit 0
fi

T=$(mktemp -d "${TMPDIR:-/var/tmp}/families-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
seed=$SRC/firmware/families.seed
generate() { sh "$SRC/tools/gen-families.sh" --pci-ids "$pci" --out "$T/table" "$@"; }
refuses() {
	if generate "$@" > "$T/refused.log" 2>&1; then
		echo "FAIL: $reason was accepted" >&2
		exit 1
	fi
	grep -Fq "$reason" "$T/refused.log" || { cat "$T/refused.log" >&2; exit 1; }
	cmp "$SRC/firmware/families.table" "$T/table"
	echo "ok   family generator refuses $reason and preserves output"
}

generate --mesa "$mesa" 2> "$T/inferred.log"
cmp "$SRC/firmware/families.table" "$T/table"
echo 'ok   family generator reproduces the tracked table'
grep -Fq '1002:7590 navi44: inferred PCI/chip association' "$T/inferred.log"
grep -Fq '1002:15c8 phoenix2: inferred PCI/chip association' "$T/inferred.log"
grep -Fq 'id 1002:15c8 chip phoenix2 status recognized gc unknown basis inferred gfx gfx1103' "$T/table"
echo 'ok   family generator discloses the inferred Navi 44 and Phoenix2 associations'

sed 's/1002:7590 chip navi44/1002:73bf chip navi44/' "$seed" > "$T/wrong-id.seed"
reason='1002:73bf: Mesa device table names'
refuses --mesa "$mesa" --seed "$T/wrong-id.seed"
sed 's/1002:7480 chip navi33/1002:150e chip navi33/' "$seed" > "$T/wrong-id.seed"
reason='1002:150e: Mesa device table has CHIP_STRIX1'
refuses --mesa "$mesa" --seed "$T/wrong-id.seed"
sed 's/^# mesa-revision .*/# mesa-revision 0000000000000000000000000000000000000000/' "$seed" > "$T/wrong-pin.seed"
reason='differs from seed pin'
refuses --mesa "$mesa" --seed "$T/wrong-pin.seed"

# A scratch worktree view reuses the original commit objects. Only the three
# input files are needed and the original checkout is read-only here.
mesa_tables=src/amd/common
mkdir -p "$T/mesa/$mesa_tables"
printf 'gitdir: %s\n' "$(git -C "$mesa" rev-parse --absolute-git-dir)" > "$T/mesa/.git"
for table in amd_family.h amd_family.c amdgpu_devices.c; do
	cp "$mesa/$mesa_tables/$table" "$T/mesa/$mesa_tables/$table"
done
printf '\n/* changed locally */\n' >> "$T/mesa/$mesa_tables/amdgpu_devices.c"
reason="Mesa $mesa_tables/amdgpu_devices.c differs from"
refuses --mesa "$T/mesa"

sed '/1002:7590/s/gc 12.0.0/gc 11.5.0/' "$seed" > "$T/wrong-gc.seed"
reason='1002:7590: manifest GC'
refuses --mesa "$mesa" --seed "$T/wrong-gc.seed"

mkdir "$T/products"
sh "$SRC/tools/register-products.sh" "$T/products"
for output in devices.manifest families.seed families.table tunables.table gpufw-manifest.json; do
	cmp "$SRC/firmware/$output" "$T/products/$output"
	echo "ok   registered products reproduce $output"
done

# Refresh a private copy. Discover the write set even for byte-identical pins.
mkdir "$T/refresh"
cp -R "$SRC/firmware" "$SRC/tools" "$T/refresh/"
(
	cd "$T/refresh"
	find firmware -type f -exec touch -t 200001010000 {} +
	touch -t 200001020000 "$T/marker"
	sh tools/register-products.sh firmware "$SRC/firmware/devices.manifest"
	find firmware -type f -newer "$T/marker" | sort > "$T/written"
	sed -n '/^After `make manifest`/,/^### /s/^    firmware\//firmware\//p' "$SRC/README.md" | sort > "$T/documented"
	diff -u "$T/written" "$T/documented"
	echo "ok   refresh checklist matches every published file"
	cp -R firmware snapshot
	sh tools/register-products.sh firmware
	diff -ru snapshot firmware
	echo "ok   products reproduce refreshed firmware"
)
