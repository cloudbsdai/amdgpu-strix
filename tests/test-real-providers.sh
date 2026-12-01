#!/bin/sh
# test-real-providers.sh [BUILDDIR]: positive and negative tests for the real providers
# (module build, firmware fetch from the pinned upstream source, kldload, panel check), the
# manifest generator and the first-light loader tunables. The real providers run for real; the
# system commands they call (make, the compiler, kldload, dmesg, sysctl) are fakes from
# tests/fakebin, and kernel source, the drm-kmod archive and upstream firmware are fixtures
# written here. Nothing is loaded and nothing is built. Scratch is BUILDDIR/tmp. Not for root.
# SPDX-License-Identifier: BSD-2-Clause
set -u
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
SRC=$(cd "$(dirname "$0")/.." && pwd)
BUILD=$(cd "${STRIX_BUILD:-${1:-$SRC/build}}" && pwd) || exit 2
[ "$(id -u)" != 0 ] || { echo "run the tests as a normal user, not root" >&2; exit 2; }
FX=$SRC/tests/fixtures
FB=$SRC/tests/fakebin
ARCH=$(sh "$SRC/tools/arch.sh") || exit 2
SERVER=$BUILD/server
T=$BUILD/tmp/rp.$$
mkdir -p "${T:?}/tmp"
trap 'chmod -R u+w "${T:?}" 2>/dev/null; rm -rf "${T:?}"' EXIT
export TMPDIR=$T/tmp
PASS=0 FAILN=0 N=0
t() { _d=$1; shift; if "$@"; then PASS=$((PASS + 1)); else FAILN=$((FAILN + 1)); echo "FAIL: $_d"; echo "      rc=${RC:-} out: $(printf '%s' "${OUT:-}" | head -c 700 | tr '\n' '|')"; fi; }
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
hasnt() { ! has "$1"; }
rc() { [ "$RC" = "$1" ]; }
exists() { [ -e "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
same() { [ "$1" = "$2" ]; }
inlog() { grep -qF -- "$1" "$T/fake.log" 2>/dev/null; }
notinlog() { ! inlog "$1"; }
sha() { sha256 -q "$1"; }

# ---- fixtures ----------------------------------------------------------------
for f in kernel-match kernel-newk; do sed -e "s/^ARCH=.*/ARCH=$ARCH/" "$FX/$f.txt" > "$T/$f.txt"; done
KNEW=$(sed -n 's/^K=//p' "$T/kernel-newk.txt")
# a stage copy the tests can change (pins, patches, manifest, tables)
rm -rf "${T:?}/st"; cp -R "$BUILD/stage" "$T/st"
SH=$T/st/usr/local/share/strix-amdgpu
TOOL=$T/st/usr/local/sbin/strix-amdgpu
mk_src() { # mk_src DIR K: a kernel source tree of that version
	mkdir -p "$1/sys/sys" "$1/sys/conf" "$1/sys/compat/linuxkpi/common" "$1/sys/$ARCH"
	printf '#define __FreeBSD_version %s\n' "$2" > "$1/sys/sys/param.h"
	echo 'LINUXKPI_GENSRCS+= x' > "$1/sys/conf/kmod.mk"
}
mk_src "$T/src" "$KNEW"
mk_src "$T/oldsrc" 1600029
mkdir -p "$T/oldsrc2/sys/sys"; printf '#define __FreeBSD_version %s\n' "$KNEW" > "$T/oldsrc2/sys/sys/param.h"   # no linuxkpi, no kmod.mk
# the drm-kmod archive: a tiny tree, and the pins that name it
mkdir -p "$T/mk/drm-kmod-drm_test/amd/amdgpu"
echo hello > "$T/mk/drm-kmod-drm_test/hello.txt"; echo 'all:' > "$T/mk/drm-kmod-drm_test/Makefile"
mkdir -p "$T/up"; tar -czf "$T/up/drm.tgz" -C "$T/mk" drm-kmod-drm_test
cat > "$T/p1.diff" <<'EOF'
--- hello.txt.orig
+++ hello.txt
@@ -1 +1,2 @@
 hello
+patched
EOF
cat > "$T/p2.diff" <<'EOF'
--- hello.txt.orig
+++ hello.txt
@@ -1,2 +1,3 @@
 hello
 patched
+arm
EOF
cat > "$T/bad.diff" <<'EOF'
--- hello.txt.orig
+++ hello.txt
@@ -1 +1,2 @@
 world
+never
EOF
set_pins() { # set_pins URL: pins that name the test archive, with its real size and hash
	printf 'drmkmod tag drm_test\ndrmkmod version 6.12.110\ndrmkmod size %s\ndrmkmod sha256 %s\ndrmkmod url %s\n' "$(wc -c < "$T/up/drm.tgz" | tr -d ' ')" "$(sha "$T/up/drm.tgz")" "$1" > "$SH/build.pins"
}
set_series() { rm -rf "${SH:?}/patches"; mkdir -p "$SH/patches"; : > "$SH/patches/series"; for _l in "$@"; do _f=${_l%% *}; cp "$T/$_f" "$SH/patches/$_f"; echo "$_l" >> "$SH/patches/series"; done; }
set_pins "file://$T/up/drm.tgz"
set_series "p1.diff 0 all" "p2.diff 0 aarch64"
# fake toolchain and system commands
mkdir -p "$T/tb" "$T/fb"; cp "$FB"/toolchain/* "$T/tb/"; ln -s /usr/bin/patch "$T/tb/patch"; cp "$FB"/system/* "$T/fb/"
DM_GOOD=$T/dmesg.good; cat > "$DM_GOOD" <<'EOF'
[drm] amdgpu kernel modesetting enabled.
[drm] Display Core v3.2.301 initialized on DCN 3.5
[drm] Initialized amdgpu 3.57.0 20150101 for drmn0 on minor 0
fb0: amdgpudrmfb frame buffer device
EOF
SC_GOOD=$T/sysctl.good; printf 'kern.ostype: FreeBSD\nsys.device.drmn0.card0-eDP-1.status: connected\n' > "$SC_GOOD"
: > "$T/empty"

HARN="STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$T/kernel-newk.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console STRIX_SRC=$T/src STRIX_TOOLBIN=$T/tb FAKE_LOG=$T/fake.log FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$SC_GOOD STRIX_PANEL_WAIT=1"
XENV=
newroot() { N=$((N + 1)); ROOT=$T/r$N; mkdir -p "$ROOT"; XENV=; : > "$T/console"; : > "$T/fake.log"; }
run() { OUT=$(env $HARN $XENV PATH="$T/fb:$PATH" STRIX_ROOT=$ROOT timeout 120 "$TOOL" "$@" 2>&1); RC=$?; }
S=var/db/strix-amdgpu
B=boot/modules

echo "== 1. kmod.build: the build, positive"
newroot; run build --out "$T/o1"
t "build with matching local source succeeds" rc 0
t "all four modules are staged" test -f "$T/o1/amdgpu.ko" -a -f "$T/o1/drm.ko" -a -f "$T/o1/ttm.ko" -a -f "$T/o1/dmabuf.ko"
t "the module's sha256 is printed" has "$(sha "$T/o1/amdgpu.ko")"
t "make runs with -j half of hw.ncpu (8 -> 4)" inlog "-j4 all"
t "make is given the matching kernel source" inlog "SYSDIR=$T/src/sys"
t "the base linker is named" inlog "LD=ld.lld"
t "objcopy is the base one" inlog "OBJCOPY=$T/tb/objcopy"
t "the base toolchain comes first in PATH" inlog "PATH=$T/tb:/bin:"
t "the overlay patches were applied before the build" inlog "hello.txt: hello patched"
t "an arm64-only patch is applied only on arm64" sh -c "if [ $ARCH = arm64 ]; then grep -q 'hello patched arm' $T/fake.log; else ! grep -q 'hello patched arm' $T/fake.log; fi"
t "build.json records the kernel key" grep -q "\"kernel\":{\"arch\":\"$ARCH\",\"k\":$KNEW,\"ident\":\"GENERIC\"}" "$T/o1/build.json"
t "build.json records the drm-kmod version as string and integers" grep -q '"version":{"string":"6.12.110","major":6,"minor":12,"patch":110}' "$T/o1/build.json"
t "build.json records the module sha256" grep -q "\"sha256\":\"$(sha "$T/o1/amdgpu.ko")\"" "$T/o1/build.json"
t "build.json records the package version as integers" grep -q '"package":{"string":"[0-9.]*","major":[0-9]*,"minor":[0-9]*,"patch":[0-9]*}' "$T/o1/build.json"
t "build.json says LLD" grep -q '"linker":"LLD"' "$T/o1/build.json"
newroot; XENV="STRIX_JOBS=3"; run build --out "$T/o1b"
t "STRIX_JOBS overrides the job count" inlog "-j3 all"
newroot; XENV="FAKE_NCPU=1"; run build --out "$T/o1c"
t "one CPU still builds with -j1" inlog "-j1 all"

echo "== 1b. kmod.build: install puts the modules in place, uninstall removes them"
newroot; run install
t "install builds and succeeds" rc 0
t "install reports a built module" has "module (built)"
for m in amdgpu drm ttm dmabuf; do t "install placed $m.ko" exists "$ROOT/$B/$m.ko"; done
t "the build record is in the state directory" exists "$ROOT/$S/build.json"
t "the state lists the modules" grep -q '^kmod_files=amdgpu dmabuf ttm drm$' "$ROOT/$S/state"
t "the state records each sha256" grep -q "^sha256_drm=$(sha "$ROOT/$B/drm.ko")" "$ROOT/$S/state"
run install
t "a second install changes nothing" has "already installed"
run uninstall
t "uninstall succeeds" rc 0
for m in amdgpu drm ttm dmabuf; do t "uninstall removed $m.ko" absent "$ROOT/$B/$m.ko"; done
t "uninstall removed the build record" absent "$ROOT/$S/build.json"

echo "== 1c. kmod.build: refusals (each says what and one next step)"
chk_refusal() { # chk_refusal DESC RC TEXT: refused with the code, the text and a next step; nothing installed
	t "$1: refused ($2)" rc "$2"; t "$1: says why" has "$3"; t "$1: gives a next step" has "next:"; t "$1: nothing installed" absent "$ROOT/$B"
}
newroot; XENV="STRIX_SRC=$T/oldsrc"; run install
chk_refusal "source of another version" 3 "does not match this kernel"
cp "$SH/kmods.index" "$T/kmods.index.keep"; : > "$SH/kmods.index"
newroot; XENV="STRIX_SRC=$T/oldsrc"; run install
chk_refusal "source of another version and none offered" 3 "no kernel source"
t "source of another version: names the version it found" has "is version 1600029, the running kernel is $KNEW"
cp "$T/kmods.index.keep" "$SH/kmods.index"
t "source of another version: nothing was built" notinlog "make "
newroot; XENV="STRIX_SRC=$T/oldsrc2"; run install
chk_refusal "source without linuxkpi" 3 "does not match this kernel"
newroot; XENV="STRIX_SRC=$T/nosuch"; run install
chk_refusal "no kernel source at all (the offered archive is not it either)" 3 "does not match this kernel"
newroot; set_pins "file://$T/up/missing.tgz"; run install; set_pins "file://$T/up/drm.tgz"
chk_refusal "no network for the drm-kmod source" 5 "cannot fetch the drm-kmod source"
t "no network: the next step names the offline variable" has "STRIX_DRM_URL"
newroot; cp "$T/up/drm.tgz" "$T/up/bad.tgz"; printf 'X' | dd of="$T/up/bad.tgz" bs=1 seek=100 conv=notrunc 2>/dev/null; XENV="STRIX_DRM_URL=file://$T/up/bad.tgz"; run install
chk_refusal "tampered drm-kmod archive" 4 "failed its size or sha256 check"
newroot; mkdir -p "$T/tb2"; cp "$T/tb"/* "$T/tb2/" 2>/dev/null; rm -f "$T/tb2/cc"; XENV="STRIX_TOOLBIN=$T/tb2"; run install
chk_refusal "compiler missing" 3 "cc is missing"
newroot; mkdir -p "$T/tb3"; cp "$T/tb"/* "$T/tb3/"; printf '#!/bin/sh\necho GNU ld 2.17\n' > "$T/tb3/ld.lld"; XENV="STRIX_TOOLBIN=$T/tb3"; run install
chk_refusal "linker that is not LLD" 3 "does not report LLD"
newroot; XENV="STRIX_MIN_FREE_MB=999999999"; run install
chk_refusal "not enough disk space" 1 "MB are free"
t "not enough disk space: nothing was built" notinlog "make "
newroot; XENV="FAKE_MAKE_FAIL=cc:_error"; run install
t "a build that fills the disk: refused (1)" rc 1
newroot; XENV="FAKE_MAKE_FAIL=write_error:_No_space_left_on_device"; run install
chk_refusal "a build that runs out of space" 1 "ran out of disk space"
newroot; XENV="FAKE_MAKE_FAIL=cc:_error:_unknown_type_name"; run install
chk_refusal "a failing build" 1 "the module build failed"
t "a failing build: the last lines of the log are shown" has "unknown type name"
newroot; XENV="FAKE_NOLLD=1"; run install
chk_refusal "a module linked by GNU ld" 3 "was not linked by LLD"
set_series "bad.diff 0 all"; newroot; run install; set_series "p1.diff 0 all" "p2.diff 0 aarch64"
chk_refusal "an overlay patch that does not apply" 3 "bad.diff does not apply"
newroot; XENV="STRIX_JOBS=abc"; run install
t "bad STRIX_JOBS: usage error (2)" rc 2
newroot; XENV="STRIX_DRM_URL=ftp://x/y"; run install
t "drm-kmod URL that is not https or file: usage error (2)" rc 2
newroot; run build --out "$T/o2"; XENV="STRIX_KERNEL_FILE=$FX/kernel-match.txt"
t "positive: build when a prebuilt module for the kernel exists in the package index uses it" test -f "$T/o2/amdgpu.ko"

echo "== 1d. kmod.build: a published prebuilt archive"
PRE=$T/pre; mkdir -p "$PRE/mk"
for m in amdgpu drm ttm dmabuf; do printf 'ELF prebuilt %s\nLinker: LLD 19.1.0\n' "$m" > "$PRE/mk/$m.ko"; done
tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko
mk_index() { printf 'module %s %s GENERIC %s %s mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" "$(sha "$PRE/mods.tar")" > "$PRE/index"; }
mk_index
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/o3"
t "a matching prebuilt archive is used (0)" rc 0
t "the prebuilt modules are the published ones" same "$(sha "$T/o3/drm.ko")" "$(sha "$PRE/mk/drm.ko")"
t "the build is not run" notinlog "make "
t "the record says prebuilt" grep -q '"how":"prebuilt"' "$T/o3/build.json"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
t "install with a prebuilt archive succeeds" rc 0
t "install says prebuilt" has "module (prebuilt)"
t "install without a source tree needs none" notinlog "make "
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_SRC=$T/nosuch"; run install
t "prebuilt archive needs no kernel source" rc 0
printf 'module %s %s GENERIC %s 0000000000000000000000000000000000000000000000000000000000000000 mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" > "$PRE/index"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with a wrong sha256" 4 "failed their size or sha256 check"
t "prebuilt with a wrong sha256: never built instead" notinlog "make "
mk_index; printf 'module %s %s OTHERIDENT %s %s mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" "$(sha "$PRE/mods.tar")" > "$PRE/index"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/o4"
t "an archive for another ident is not used: it builds (0)" rc 0
t "an archive for another ident: make ran" inlog "make "
mk_index; printf 'ELF\nGNU ld\n' > "$PRE/mk/drm.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko; mk_index
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with a module not linked by LLD" 4 "not linked by LLD"
printf 'x' > "$PRE/mk/extra.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko extra.ko; mk_index
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with an extra file" 4 "does not hold exactly"
newroot; XENV="STRIX_PREBUILT_URL=ftp://x"; run install
t "prebuilt URL that is not https or file: usage error (2)" rc 2

echo "== 2. firmware: a real fetch from the pinned upstream source, hashes from the generator"
UP=$T/fwup; COMMIT=0123456789abcdef0123456789abcdef01234567
mkdir -p "$UP/$COMMIT"; sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"
cp "$SH/devices.manifest" "$T/mock.manifest"
OUT=$(TMPDIR=$T/tmp sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$UP/@COMMIT@/@NAME@" --out "$T/gen.manifest" 2>&1); RC=$?
t "gen-manifest from a source succeeds" rc 0
t "gen-manifest writes the revision" grep -q "^revision $COMMIT\$" "$T/gen.manifest"
t "gen-manifest writes the source template" grep -q "^fwsource url file://$UP/@COMMIT@/@NAME@\$" "$T/gen.manifest"
t "gen-manifest writes the source commit" grep -q "^fwsource commit $COMMIT\$" "$T/gen.manifest"
BADH=0
while read -r k s n sz h; do case $k in file|optional) [ "$(sha "$UP/$COMMIT/$n")" = "$h" ] && [ "$(wc -c < "$UP/$COMMIT/$n" | tr -d ' ')" = "$sz" ] || BADH=1 ;; esac; done < "$T/gen.manifest"
t "every generated hash and size is the real file's" same "$BADH" 0
t "gen-manifest keeps the chip table" same "$(grep -c '^chip ' "$T/gen.manifest")" "$(grep -c '^chip ' "$T/mock.manifest")"
t "gen-manifest fetched nothing it keeps" sh -c "ls $T/tmp | grep -c gen-manifest | grep -q '^0\$'"
OUT=$(TMPDIR=$T/tmp sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --from-dir "$UP/$COMMIT" 2>&1); RC=$?
t "gen-manifest --from-dir succeeds and prints the manifest" rc 0
rm -f "$UP/$COMMIT/gc_11_5_0_pfp.bin"
rm -f "$T/gen2.manifest"; OUT=$(TMPDIR=$T/tmp sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$UP/@COMMIT@/@NAME@" --out "$T/gen2.manifest" 2>&1); RC=$?
t "gen-manifest: a required file that cannot be fetched fails (1)" rc 1
t "gen-manifest: names the file" has "gc_11_5_0_pfp.bin"
t "gen-manifest: writes nothing when it fails" absent "$T/gen2.manifest"
sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"; rm -f "$UP/$COMMIT/isp_4_1_1.bin"
OUT=$(TMPDIR=$T/tmp sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$UP/@COMMIT@/@NAME@" --out "$T/gen3.manifest" 2>&1); RC=$?
t "gen-manifest: an absent optional file is left out (0)" rc 0
t "gen-manifest: says so" has "isp_4_1_1.bin"
t "gen-manifest: the line is gone" sh -c "! grep -q isp_4_1_1 $T/gen3.manifest"
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit main --manifest "$T/mock.manifest" 2>&1); RC=$?
t "gen-manifest: a branch name instead of a commit is refused (2)" rc 2
OUT=$(sh "$SRC/tools/gen-manifest.sh" --manifest "$T/mock.manifest" 2>&1); RC=$?
t "gen-manifest: no commit is refused (2)" rc 2
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --url-template http://x/@NAME@ 2>&1); RC=$?
t "gen-manifest: a plain http template is refused (2)" rc 2
# the committed manifest: generated, pinned, no stand-ins
RM=$SRC/firmware/devices.manifest
t "the shipped manifest names a full upstream revision" sh -c "grep -Eq '^revision [0-9a-f]{40}\$' $RM"
t "the shipped manifest's source commit equals its revision" same "$(sed -n 's/^revision //p' "$RM")" "$(sed -n 's/^fwsource commit //p' "$RM")"
t "the shipped manifest has no stand-in or mock hashes" sh -c "! grep -qi 'mock\|stand-in' $RM"
t "every shipped file line has a 64 hex hash and a size" sh -c "awk '\$1==\"file\"||\$1==\"optional\"{ if (\$5 !~ /^[0-9a-f]{64}\$/ || \$4 !~ /^[0-9]+\$/) bad=1; n++ } END{exit (bad || n < 20)}' $RM"
t "the shipped manifest's source is https" sh -c "grep -Eq '^fwsource url https://' $RM"
t "firmware blobs are not committed" sh -c "! find $SRC -name '*.bin' -not -path '*/build/*' | grep -q ."

# install against the generated manifest: the source is the fixture upstream, and the release server's firmware directory is not used
sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"
cp "$T/gen.manifest" "$SH/devices.manifest"
newroot; run install
t "install fetches every file from the pinned upstream source (0)" rc 0
GOODFW=1
while read -r k s n sz h; do case $k in file) [ "$s" = strix ] && { [ "$(sha "$ROOT/boot/firmware/amdgpu/$n" 2>/dev/null)" = "$h" ] || GOODFW=0; } ;; esac; done < "$SH/devices.manifest"
t "every installed firmware file matches the generated hash" same "$GOODFW" 1
printf 'X' | dd of="$UP/$COMMIT/gc_11_5_0_me.bin" bs=1 seek=3 conv=notrunc 2>/dev/null
newroot; run install
t "a tampered upstream file is refused (4)" rc 4
t "a tampered upstream file: names the file" has "gc_11_5_0_me.bin"
t "a tampered upstream file: no firmware installed" absent "$ROOT/boot/firmware/amdgpu/gc_11_5_0_me.bin"
t "a tampered upstream file: no module installed" absent "$ROOT/$B/amdgpu.ko"
sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"; rm -f "$UP/$COMMIT/vcn_4_0_5.bin"
newroot; run install
t "an upstream file that is missing: network refusal (5)" rc 5
t "an upstream file that is missing: says where from" has "$UP/$COMMIT/vcn_4_0_5.bin"
t "an upstream file that is missing: next step is the offline form" has "--from-dir"
sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"
mkdir -p "$T/other"; cp "$UP/$COMMIT"/*.bin "$T/other/"; rm -rf "${UP:?}/$COMMIT"
newroot; XENV="STRIX_FW_URL=file://$T/other/@NAME@"; run install
t "STRIX_FW_URL replaces the source, still hash-checked (0)" rc 0
newroot; XENV="STRIX_FW_URL=file://$T/o;ther/@NAME@"; run install
t "a firmware URL with odd characters is refused (2)" rc 2
newroot; XENV="STRIX_FW_URL=http://x/@NAME@"; run install
t "a firmware URL that is plain http is refused (2)" rc 2
# restore the mock manifest for the rest
cp "$BUILD/stage/usr/local/share/strix-amdgpu/devices.manifest" "$SH/devices.manifest"

echo "== 3. loader tunables: first-light defaults, strictly validated"
newroot; run install
LC=$ROOT/boot/loader.conf.d/strix-amdgpu.conf
t "install writes the loader tunables file" exists "$LC"
t "Strix first light: dcdebugmask 0xc10" grep -q '^compat.linuxkpi.amdgpu_dcdebugmask="0xc10"$' "$LC"
t "Strix first light: runpm 0" grep -q '^compat.linuxkpi.amdgpu_runpm="0"$' "$LC"
V=$(sed -n 's/^compat.linuxkpi.amdgpu_dcdebugmask="\(.*\)"$/\1/p' "$LC")
t "IPS is off (DC_DISABLE_IPS 0x800 is set)" test $(( V & 0x800 )) -ne 0
t "PSR is off (DC_DISABLE_PSR 0x10 is set)" test $(( V & 0x10 )) -ne 0
t "Panel Replay is off (0x400 is set)" test $(( V & 0x400 )) -ne 0
t "the tunables file is listed for uninstall" grep -q "loader.conf.d/strix-amdgpu.conf" "$ROOT/$S/files"
run uninstall
t "uninstall removes the tunables file" absent "$LC"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-navi33.txt"; run install --test-device
t "the test device installs with --test-device" rc 0
t "Navi 33 first light: dcdebugmask 0x410 (no IPS on that display engine)" grep -q '^compat.linuxkpi.amdgpu_dcdebugmask="0x410"$' "$ROOT/boot/loader.conf.d/strix-amdgpu.conf"
newroot; run --tune compat.linuxkpi.amdgpu_dcdebugmask=0x800 install
t "an accepted --tune value replaces the default" grep -q '^compat.linuxkpi.amdgpu_dcdebugmask="0x800"$' "$ROOT/boot/loader.conf.d/strix-amdgpu.conf"
newroot; run --tune compat.linuxkpi.amdgpu_runpm=2 install
t "an accepted set value is written" grep -q '^compat.linuxkpi.amdgpu_runpm="2"$' "$ROOT/boot/loader.conf.d/strix-amdgpu.conf"
for bad in compat.linuxkpi.amdgpu_dcdebugmask=0x4 compat.linuxkpi.amdgpu_dcdebugmask=0x10000 compat.linuxkpi.amdgpu_dcdebugmask=zz compat.linuxkpi.amdgpu_runpm=7 compat.linuxkpi.amdgpu_runpm=on compat.linuxkpi.amdgpu_nosuch=1; do
	newroot; run --tune "$bad" install
	t "refused, never clamped: $bad (2)" rc 2
	t "refused: $bad: says why" has "--tune refused"
	t "refused: $bad: nothing installed" absent "$ROOT/boot"
done
newroot; run --tune 'x=$(id)' install
t "a malformed --tune is a usage error (2)" rc 2
newroot; run --json tunables
t "tunables --json lists the knob and its accepted bits" has '"name":"compat.linuxkpi.amdgpu_dcdebugmask","kind":"mask","accepted":["0x10","0x200","0x400","0x800","0x1000","0x2000"]'
t "tunables --json gives the chosen value" has '"value":"0xc10"'
run tunables
t "tunables prints the table" has "compat.linuxkpi.amdgpu_runpm"
run --tune compat.linuxkpi.amdgpu_runpm=9 tunables
t "tunables refuses a bad --tune (2)" rc 2
cp "$SH/tunables.table" "$T/tunables.good"
echo 'first strix compat.linuxkpi.amdgpu_dcdebugmask 0x4' >> "$SH/tunables.table"
newroot; run install
t "a table whose first-light value fails its own row is refused (1)" rc 1
t "that refusal says the table is broken" has "tunables table is broken"
t "that refusal installs nothing" absent "$ROOT/boot"
cp "$T/tunables.good" "$SH/tunables.table"

echo "== 4. kld.real: refusals, the plan, the load order, unload on failure"
inst() { newroot; run install; }
inst; t "setup install" rc 0
run load
t "load succeeds with the real kld and panel providers" rc 0
t "the plan is printed first" has "load plan"
t "the plan shows the module hashes" has "$(sha "$ROOT/$B/amdgpu.ko")"
t "the plan shows the device" has "1002:150e"
t "the plan shows the loader tunables" has "amdgpu_dcdebugmask=0xc10"
LOADS=$(grep '^kldload' "$T/fake.log" | sed 's|.*/||' | tr '\n' ' ')
t "modules load dependencies first" same "$LOADS" "dmabuf.ko ttm.ko drm.ko amdgpu.ko "
t "the panel is reported lit" has "panel is lit"
inst; XENV="FAKE_LOADED=amdgpu"; run load
t "an already loaded driver is not loaded again" notinlog "kldload"
inst; run --dry-run load
t "load --dry-run succeeds without root" rc 0
t "load --dry-run prints the plan" has "load plan"
t "load --dry-run says what it would do" has "would kldload dmabuf ttm drm amdgpu"
t "load --dry-run loads nothing" notinlog "kldload"
inst; XENV="STRIX_TEST_NOCHECK=1"; printf 'X' | dd of="$ROOT/boot/firmware/amdgpu/gc_11_5_0_pfp.bin" bs=1 seek=3 conv=notrunc 2>/dev/null; run load
t "provider refuses (3) when the firmware does not verify" rc 3
t "provider refusal names the firmware" has "firmware is not verified"
t "provider refusal: nothing was loaded" notinlog "kldload"
t "provider refusal: the console says nothing was loaded" grep -q "Nothing was loaded" "$T/console"
inst; sed -e "s/^ARCH=.*/ARCH=$ARCH/" "$FX/kernel-match.txt" > "$T/km.txt"; XENV="STRIX_TEST_NOCHECK=1 STRIX_KERNEL_FILE=$T/km.txt"; run load
t "provider refuses (3) when the kernel ident or number differs" rc 3
t "provider refusal names the kernel" has "kernel ident differs"
t "provider refusal: nothing was loaded" notinlog "kldload"
inst; XENV="STRIX_TEST_NOCHECK=1"; printf 'ELF other\nLinker: LLD\n' > "$ROOT/$B/drm.ko"; run load
t "provider refuses (3) when a module differs from what install verified" rc 3
t "provider refusal names the module" has "drm.ko differs"
t "provider refusal: nothing was loaded" notinlog "kldload"
inst; XENV="STRIX_TEST_NOCHECK=1"; rm -f "$ROOT/$B/ttm.ko"; run load
t "provider refuses (3) when a module file is missing" rc 3
inst; XENV="STRIX_TEST_NOCHECK=1 STRIX_PCI_FILE=$FX/pci-navi33.txt"; run load
t "a different GPU than the one installed for: refused (3)" rc 3
inst; XENV="FAKE_KLDLOAD_FAIL=amdgpu"; run load
t "a failing kldload: load fails (1)" rc 1
t "a failing kldload: the loaded dependencies are unloaded in reverse order" same "$(grep '^kldunload' "$T/fake.log" | tr '\n' ' ')" "kldunload drm kldunload ttm kldunload dmabuf "
t "a failing kldload: the console says the module did not load" grep -q "module did not load" "$T/console"
t "a failing kldload: no panel check ran" hasnt "panel is lit"
inst; XENV="FAKE_KLDLOAD_FAIL=drm"; run load
t "a dependency that fails to load: only what was loaded is unloaded" same "$(grep '^kldunload' "$T/fake.log" | tr '\n' ' ')" "kldunload ttm kldunload dmabuf "
t "a dependency that fails to load: amdgpu is never tried" notinlog "amdgpu.ko"

echo "== 5. panel.dmesg: the panel decision from dmesg and sysctl"
inst
run load
t "panel: lit (0)" rc 0
t "panel: the evidence was kept" grep -q "Initialized amdgpu" "$ROOT/$S/panel.evidence"
t "panel: the connector is reported" has "connector:"
inst; XENV="FAKE_SYSCTL=$T/empty"; run load
t "panel: lit with no connector in sysctl but the console on the amdgpu frame buffer" rc 0
inst; XENV="FAKE_DMESG=$T/dm.noconsole"; grep -v "frame buffer" "$DM_GOOD" > "$T/dm.noconsole"; run load
t "panel: lit when only the sysctl connector shows" rc 0
inst; XENV="FAKE_DMESG=$T/dm.nofb FAKE_SYSCTL=$T/empty"; grep -v "frame buffer" "$DM_GOOD" > "$T/dm.nofb"; run load
t "panel: attach and display core ok but no connector or console: dark (1)" rc 1
t "panel dark: says no connector reports connected" has "no connector reports connected"
t "panel dark: the console has the message" grep -q "panel did not light" "$T/console"
t "panel dark: the console has the one-line way back" grep -q "strix-amdgpu uninstall && shutdown -r now" "$T/console"
t "panel dark: the error output has the way back" has "strix-amdgpu uninstall && shutdown -r now"
inst; XENV="FAKE_DMESG=$T/dm.fail"; { cat "$DM_GOOD"; echo "drmn0: amdgpu_device_ip_init failed"; } > "$T/dm.fail"; run load
t "panel: a driver failure line makes it dark (1)" rc 1
t "panel dark: quotes the failure" has "amdgpu_device_ip_init failed"
inst; XENV="FAKE_DMESG=$T/dm.dcfail"; { grep -v "Display Core" "$DM_GOOD"; echo "[drm] Display Core failed to initialize with v3.2.301!"; } > "$T/dm.dcfail"; run load
t "panel: a display core failure makes it dark (1)" rc 1
t "panel dark: says the display core failed" has "display core failed"
inst; XENV="FAKE_DMESG=$T/empty"; run load
t "panel: no sign of attach at all: dark (1)" rc 1
t "panel dark: says amdgpu never reported" has "never reported that it registered"
inst; XENV="FAKE_DMESG=$T/dm.nodc"; grep -v "Display Core" "$DM_GOOD" > "$T/dm.nodc"; run load
t "panel: attach without the display core: dark (1)" rc 1
inst; XENV="STRIX_PANEL_WAIT=abc"; run load
t "panel: a bad wait is a usage error (2)" rc 2
inst; XENV="STRIX_PANEL_WAIT=1000"; run load
t "panel: a wait over 999 is a usage error (2)" rc 2
inst; run load
t "panel: lit: no 'dark' message on the console" sh -c "! grep -q 'did not light' $T/console"

echo "== 6. the stubs are gone"
t "the real providers do not say not implemented" sh -c "! grep -rq 'not implemented\|not written yet\|not available yet' $SRC/tools/providers $SRC/README.md $SRC/man"

echo
echo "real providers: passed $PASS, failed $FAILN"
[ "$FAILN" = 0 ]
