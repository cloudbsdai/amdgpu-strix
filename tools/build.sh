#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# build.sh VERSION BUILDDIR URL [KERNELS]
# Assembles BUILDDIR/stage (the package tree) and BUILDDIR/server (what the
# installer downloads: install.sh and the package). With MOCK=1 (the tests) the server
# also holds mock modules, a mock source archive and stand-in firmware, and the manifest
# lists the stand-ins; without it the manifest is the real one and nothing is mocked.
# KERNELS is a space list of arch:K:ident for which a mock prebuilt module is made.
case ${1:-} in -h|--help) echo "usage: [MOCK=1] build.sh VERSION BUILDDIR URL [arch:K:ident ...]  (assemble BUILDDIR/stage and BUILDDIR/server; MOCK=1 adds the test mocks)"; exit 0 ;; esac
set -eu
PATH=$PATH:/sbin:/usr/sbin
V=$1 B=$2 URL=$3 SRC=$(cd "$(dirname "$0")/.." && pwd)
KERNELS=${4:-$(sh "$SRC/tools/arch.sh"):1600030:GENERIC}
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
sz() { wc -c < "$1" | tr -d ' '; }
rm -rf "$B/stage" "$B/server"; mkdir -p "$B"
S=$B/stage/usr/local; SV=$B/server
mkdir -p "$S/sbin" "$S/libexec" "$S/share/strix-amdgpu" "$S/etc" "$S/share/man/man8" "$SV"
# source layout -> installed layout
mkdir -p "$S/libexec/strix-amdgpu" "$S/share/strix-amdgpu/schemas" "$S/share/strix-amdgpu/patches" "$S/etc/devd" "$S/etc/rc.d"
cp "$SRC/tools/strix-amdgpu" "$S/sbin/"; chmod 755 "$S/sbin/strix-amdgpu"
cp -R "$SRC/tools/providers" "$S/libexec/strix-amdgpu/"
sed "s|@URL@|$URL|" "$SRC/tools/lib/lib.sh" > "$S/libexec/strix-amdgpu/lib.sh"
cp "$SRC/tools/lib/python.sh" "$SRC/tools/gpufw.py" "$S/libexec/"
cp "$SRC/tools/lib/archive.sh" "$S/libexec/strix-amdgpu/archive.sh"
cp "$SRC/tools/lib/gpufw.sh" "$S/libexec/strix-amdgpu/gpufw.sh"
cp "$SRC/tools/lib/gpufw-events.py" "$S/libexec/strix-amdgpu/gpufw-events.py"
cp "$SRC/tools/lib/gpufw-fetch.sh" "$S/libexec/strix-amdgpu/gpufw-fetch.sh"; chmod 755 "$S/libexec/strix-amdgpu/gpufw-fetch.sh"
if [ -n "${MOCK:-}" ]; then
	{ awk '$1!="file" && $1!="optional" && $1!="fwsource" && $1!="revision"' "$SRC/firmware/devices.manifest"; echo "revision mock-20260519"; sh "$SRC/tools/mkfw.sh" manifest; } > "$S/share/strix-amdgpu/devices.manifest"
else
	cp "$SRC/firmware/devices.manifest" "$S/share/strix-amdgpu/"
fi
cp "$SRC/firmware/build.pins" "$SRC/firmware/tunables.table" "$SRC/firmware/panel.markers" "$SRC/firmware/families.table" "$S/share/strix-amdgpu/"
[ ! -f "$SRC/firmware/prebuilt.pub" ] || cp "$SRC/firmware/prebuilt.pub" "$S/share/strix-amdgpu/"
cp "$SRC"/overlay/patches/* "$S/share/strix-amdgpu/patches/"
cp "$SRC/overlay/series" "$S/share/strix-amdgpu/patches/series"
cp "$SRC/docs/schemas/status.schema.json" "$S/share/strix-amdgpu/schemas/"
cp "$SRC/devd/strix-amdgpu.conf" "$S/etc/devd/"
cp "$SRC/rc.d/strix_amdgpu" "$S/etc/rc.d/"; chmod 755 "$S/etc/rc.d/strix_amdgpu"
cp "$SRC/man/strix-amdgpu.8" "$SRC/man/gpufw.8" "$S/share/man/man8/"
mkdir -p "$S/share/man/man5"; cp "$SRC/man/gpufw.conf.5" "$S/share/man/man5/"
cp "$SRC/etc/gpufw.conf.sample" "$S/etc/gpufw.conf.sample"
# gpufw: the firmware fetcher, its pinned manifest (hashes only) and the schemas of its output
mkdir -p "$S/share/gpufw/manifests"
# the amdgpu provider: its manifest is named for it, and gpufw convert is told what the manifest says about it
PROVIDER=$(sed -n 's/^GPUFW_PROVIDER=\([a-z0-9_-]*\).*/\1/p' "$SRC/tools/lib/gpufw.sh")
CONVERT_OPTS="--vendor amd --package strix-amdgpu --install-dir amdgpu"
mkdir -p "$S/libexec/gpufwlib"
cp "$SRC"/tools/gpufwlib/*.py "$S/libexec/gpufwlib/"
cp "$SRC/tools/gpufw" "$S/sbin/"; chmod 755 "$S/sbin/gpufw"
if [ -n "${MOCK:-}" ]; then
	# the stand-in firmware's manifest, written by gpufw convert from the stand-in line manifest, with a source template
	{ cat "$S/share/strix-amdgpu/devices.manifest"; echo "fwsource url https://strix.invalid/firmware/@COMMIT@/@NAME@"; } > "$B/mock-devices.manifest"
	"$SRC/tools/gpufw" --manifest-version "$V" $CONVERT_OPTS convert "$B/mock-devices.manifest" > "$S/share/gpufw/manifests/$PROVIDER.json"
else
	cp "$SRC/firmware/gpufw-manifest.json" "$S/share/gpufw/manifests/$PROVIDER.json"
fi
cp "$SRC"/schema/gpufw-*.schema.json "$S/share/gpufw/"
printf '%s\n' "$V" > "$S/share/strix-amdgpu/VERSION"
idx=$S/share/strix-amdgpu/kmods.index; : > "$idx"
if [ -n "${MOCK:-}" ]; then
	mkdir -p "$SV/firmware" "$SV/kmods" "$SV/src"
	sh "$SRC/tools/mkfw.sh" files "$SV/firmware"
	mkdir -p "$B/srctree/src/sys"; echo "MOCK SOURCE" > "$B/srctree/src/sys/MOCK"
	tar -cJf "$SV/src/src.txz" -C "$B/srctree" src; rm -rf "$B/srctree"
	for k in $KERNELS; do
		a=${k%%:*}; r=${k#*:}; kk=${r%%:*}; i=${r#*:}
		d=$a-$kk-$i; mkdir -p "$SV/kmods/$d"
		printf 'MOCK-KMOD arch=%s K=%s ident=%s prebuilt\n' "$a" "$kk" "$i" > "$SV/kmods/$d/amdgpu.ko"
		echo "kmod $a $kk $i $(sz "$SV/kmods/$d/amdgpu.ko") $(sha "$SV/kmods/$d/amdgpu.ko") $d/amdgpu.ko" >> "$idx"
	done
	echo "src $(sz "$SV/src/src.txz") $(sha "$SV/src/src.txz") src.txz" >> "$idx"
fi
tar -cf "$SV/strix-amdgpu-$V.tar" -C "$B/stage" usr
sed -e "s|@URL@|$URL|" -e "s|@VERSION@|$V|" -e "s|@PKG_SIZE@|$(sz "$SV/strix-amdgpu-$V.tar")|" -e "s|@PKG_SHA256@|$(sha "$SV/strix-amdgpu-$V.tar")|" "$SRC/install.sh" | awk -v lib="$SRC/tools/lib/archive.sh" -v py="$SRC/tools/lib/python.sh" '/^@PYTHON_LIB@$/ { while ((getline l < py) > 0) print l; next } /^@ARCHIVE_LIB@$/ { while ((getline l < lib) > 0) print l; next } { print }' > "$SV/install.sh"
chmod 755 "$SV/install.sh"
echo "built $B/stage and $B/server (version $V)"
