#!/bin/sh
# build.sh VERSION BUILDDIR URL [KERNELS]
# Assembles BUILDDIR/stage (the package tree) and BUILDDIR/server (what the
# installer downloads: the package, mock kmods, mock sources, stand-in firmware).
# KERNELS is a space list of arch:K:ident for which a mock prebuilt module is made.
case ${1:-} in -h|--help) echo "usage: build.sh VERSION BUILDDIR URL [arch:K:ident ...]  (assemble build/stage and the mock release build/server)"; exit 0 ;; esac
set -eu
PATH=$PATH:/sbin:/usr/sbin
V=$1 B=$2 URL=$3 SRC=$(cd "$(dirname "$0")/.." && pwd)
KERNELS=${4:-$(sh "$SRC/tools/arch.sh"):1600030:GENERIC}
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
sz() { wc -c < "$1" | tr -d ' '; }
rm -rf "$B/stage" "$B/server"; mkdir -p "$B"
S=$B/stage/usr/local; SV=$B/server
mkdir -p "$S/sbin" "$S/libexec" "$S/share/strix-amdgpu" "$S/etc" "$S/share/man/man8" "$SV/firmware" "$SV/kmods" "$SV/src"
# source layout -> installed layout
mkdir -p "$S/libexec/strix-amdgpu" "$S/share/strix-amdgpu/schemas" "$S/etc/devd" "$S/etc/rc.d"
cp "$SRC/tools/strix-amdgpu" "$S/sbin/"; chmod 755 "$S/sbin/strix-amdgpu"
cp -R "$SRC/tools/providers" "$S/libexec/strix-amdgpu/"
sed "s|@URL@|$URL|" "$SRC/tools/lib/lib.sh" > "$S/libexec/strix-amdgpu/lib.sh"
cp "$SRC/tools/lib/archive.sh" "$S/libexec/strix-amdgpu/archive.sh"
cp "$SRC/firmware/devices.manifest" "$S/share/strix-amdgpu/"
cp "$SRC/docs/schemas/status.schema.json" "$S/share/strix-amdgpu/schemas/"
cp "$SRC/devd/strix-amdgpu.conf" "$S/etc/devd/"
cp "$SRC/rc.d/strix_amdgpu" "$S/etc/rc.d/"; chmod 755 "$S/etc/rc.d/strix_amdgpu"
cp "$SRC/man/strix-amdgpu.8" "$S/share/man/man8/"
printf '%s\n' "$V" > "$S/share/strix-amdgpu/VERSION"
# mock server content
sh "$SRC/tools/mkfw.sh" files "$SV/firmware"
mkdir -p "$B/srctree/src/sys"; echo "MOCK SOURCE" > "$B/srctree/src/sys/MOCK"
tar -cJf "$SV/src/src.txz" -C "$B/srctree" src; rm -rf "$B/srctree"
idx=$S/share/strix-amdgpu/kmods.index; : > "$idx"
for k in $KERNELS; do
	a=${k%%:*}; r=${k#*:}; kk=${r%%:*}; i=${r#*:}
	d=$a-$kk-$i; mkdir -p "$SV/kmods/$d"
	printf 'MOCK-KMOD arch=%s K=%s ident=%s prebuilt\n' "$a" "$kk" "$i" > "$SV/kmods/$d/amdgpu.ko"
	echo "kmod $a $kk $i $(sz "$SV/kmods/$d/amdgpu.ko") $(sha "$SV/kmods/$d/amdgpu.ko") $d/amdgpu.ko" >> "$idx"
done
echo "src $(sz "$SV/src/src.txz") $(sha "$SV/src/src.txz") src.txz" >> "$idx"
tar -cf "$SV/strix-amdgpu-$V.tar" -C "$B/stage" usr
sed -e "s|@URL@|$URL|" -e "s|@VERSION@|$V|" -e "s|@PKG_SIZE@|$(sz "$SV/strix-amdgpu-$V.tar")|" -e "s|@PKG_SHA256@|$(sha "$SV/strix-amdgpu-$V.tar")|" "$SRC/install.sh" | awk -v lib="$SRC/tools/lib/archive.sh" '/^@ARCHIVE_LIB@$/ { while ((getline l < lib) > 0) print l; next } { print }' > "$SV/install.sh"
chmod 755 "$SV/install.sh"
echo "built $B/stage and $B/server (version $V)"
