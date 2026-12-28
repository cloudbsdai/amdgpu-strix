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
SC_NOCONN=$T/sysctl.noconn; printf 'kern.ostype: FreeBSD\n' > "$SC_NOCONN"
mkdir -p "$T/bl" "$T/nobl"; : > "$T/bl/amdgpu_bl0"
SC_GOOD=$T/sysctl.good; printf 'kern.ostype: FreeBSD\nsys.device.drmn0.card0-eDP-1.status: connected\n' > "$SC_GOOD"
: > "$T/empty"

HARN="STRIX_PROVIDER_NET=fake STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$T/kernel-newk.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console STRIX_SRC=$T/src STRIX_TOOLBIN=$T/tb FAKE_LOG=$T/fake.log FAKE_DMESG=$DM_GOOD FAKE_DMESG_BEFORE=$T/empty FAKE_SYSCTL=$SC_GOOD STRIX_PANEL_WAIT=1 STRIX_PANEL_CONNECTOR_WAIT=1 STRIX_BACKLIGHT_DIR=$T/bl"
XENV=
. "$SRC/tests/fixture-python.sh"
newroot() { N=$((N + 1)); ROOT=$T/r$N; target_python; XENV=; : > "$T/console"; : > "$T/fake.log"; rm -f "$T/fake.log.sc" "$T/fake.log.dm"; }
run() { OUT=$(env $HARN $XENV PATH="$T/fb:$PATH" STRIX_ROOT=$ROOT timeout 120 "$TOOL" "$@" 2>&1); RC=$?; }
S=var/db/strix-amdgpu
GF=$S/boot-guard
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
newroot; cp "$T/up/drm.tgz" "$T/up/bad.tgz"; printf 'X' >> "$T/up/bad.tgz"; XENV="STRIX_DRM_URL=file://$T/up/bad.tgz"; run install
chk_refusal "tampered drm-kmod archive" 4 "failed its size or sha256 check"
# a same-size tamper: one byte changed to a different value, so only the sha256 can catch it
newroot; cp "$T/up/drm.tgz" "$T/up/bad2.tgz"; _b=$(dd if="$T/up/bad2.tgz" bs=1 skip=100 count=1 2>/dev/null | od -An -tu1 | tr -d ' '); _n=$(( (_b + 1) % 256 ))
printf "\\$(printf '%03o' "$_n")" | dd of="$T/up/bad2.tgz" bs=1 seek=100 conv=notrunc 2>/dev/null
t "the same-size tamper really changed the file" sh -c '! cmp -s "$1" "$2" && [ "$(wc -c < "$1")" = "$(wc -c < "$2")" ]' x "$T/up/drm.tgz" "$T/up/bad2.tgz"
XENV="STRIX_DRM_URL=file://$T/up/bad2.tgz"; run install
chk_refusal "same-size tampered drm-kmod archive" 4 "failed its size or sha256 check"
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
newroot; XENV="FAKE_LINKER=lld21"; run install
t "a module of LLD 21 (no mark in it, the ld.lld link line in the log) builds (0)" rc 0
newroot; XENV="FAKE_LINKER=unmarked"; run install
chk_refusal "a module with no mark and no ld.lld link line in the log" 3 "was not linked by LLD"
newroot; XENV="FAKE_LINKER=gold"; run install
chk_refusal "a module with the gold note, whatever the log says" 3 "was not linked by LLD"
set_series "bad.diff 0 all"; newroot; run install; set_series "p1.diff 0 all" "p2.diff 0 aarch64"
chk_refusal "an overlay patch that does not apply" 3 "bad.diff does not apply"
newroot; XENV="STRIX_JOBS=abc"; run install
t "bad STRIX_JOBS: usage error (2)" rc 2
newroot; XENV="STRIX_DRM_URL=ftp://x/y"; run install
t "drm-kmod URL that is not https or file: usage error (2)" rc 2
newroot; run build --out "$T/o2"; XENV="STRIX_KERNEL_FILE=$FX/kernel-match.txt"
t "positive: build when a prebuilt module for the kernel exists in the package index uses it" test -f "$T/o2/amdgpu.ko"

echo "== 1d. kmod.build: a published prebuilt archive"
# the package ships prebuilt.pub; these cases are about a package with no key, so the staged copy is set aside
[ -f "$SH/prebuilt.pub" ] || { echo "FAIL: the staged package has no prebuilt.pub"; FAILN=$((FAILN + 1)); }
cp "$SH/prebuilt.pub" "$T/shipped.pub"; rm -f "$SH/prebuilt.pub"
PRE=$T/pre; mkdir -p "$PRE/mk"
for m in amdgpu drm ttm dmabuf; do printf 'ELF prebuilt %s\nLinker: LLD 19.1.0\n' "$m" > "$PRE/mk/$m.ko"; done
tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko
mk_index() { printf 'module %s %s GENERIC %s %s mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" "$(sha "$PRE/mods.tar")" > "$PRE/index"; }
mk_index
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/o3"
t "a matching prebuilt archive is used (0)" rc 0
t "the prebuilt modules are the published ones" same "$(sha "$T/o3/drm.ko")" "$(sha "$PRE/mk/drm.ko")"
t "the build is not run" notinlog "make "
t "the record says prebuilt" grep -q '"how":"prebuilt"' "$T/o3/build.json"
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run install
t "install with a prebuilt archive succeeds" rc 0
t "install says prebuilt" has "module (prebuilt)"
t "install without a source tree needs none" notinlog "make "
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE STRIX_SRC=$T/nosuch"; run install
t "prebuilt archive needs no kernel source" rc 0
printf 'module %s %s GENERIC %s 0000000000000000000000000000000000000000000000000000000000000000 mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" > "$PRE/index"
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with a wrong sha256" 4 "failed their size or sha256 check"
t "prebuilt with a wrong sha256: never built instead" notinlog "make "
mk_index; printf 'module %s %s OTHERIDENT %s %s mods.tar\n' "$ARCH" "$KNEW" "$(wc -c < "$PRE/mods.tar" | tr -d ' ')" "$(sha "$PRE/mods.tar")" > "$PRE/index"
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/o4"
t "an archive for another ident is not used: it builds (0)" rc 0
t "an archive for another ident: make ran" inlog "make "
mk_index; printf 'ELF\nGNU ld\n' > "$PRE/mk/drm.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko; mk_index
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with a module not linked by LLD" 4 "not linked by LLD"
printf 'ELF\n.note.gnu.gold-version\n' > "$PRE/mk/drm.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko; mk_index
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "prebuilt archive with a module that carries the gold note" 4 "not linked by LLD"
printf 'ELF prebuilt drm, LLD 21 writes no linker mark\n' > "$PRE/mk/drm.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko; mk_index
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/o5"
t "unmarked prebuilt without linker evidence is refused" rc 4
sed 's/$/ linker=lld21/' "$PRE/index" > "$T/declared"; cp "$T/declared" "$PRE/index"
run build --out "$T/oUnsigned"
t "unsigned linker declaration is refused" rc 4
printf 'x' > "$PRE/mk/extra.ko"; tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko extra.ko; mk_index
newroot; XENV="STRIX_PREBUILT_ALLOW_UNSIGNED=1 STRIX_PREBUILT_URL=file://$PRE"; run install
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
sh "$SRC/tools/mkfw.sh" files "$UP/$COMMIT"; rm -f "$UP/$COMMIT/umsch_mm_4_0_0.bin"
OUT=$(TMPDIR=$T/tmp sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$UP/@COMMIT@/@NAME@" --out "$T/gen3.manifest" 2>&1); RC=$?
t "gen-manifest: an absent optional file is left out (0)" rc 0
t "gen-manifest: says so" has "umsch_mm_4_0_0.bin"
t "gen-manifest: the line is gone" sh -c "! grep -q umsch_mm_4_0_0 $T/gen3.manifest"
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
# the installer fetches with gpufw, which reads its own manifest: written from the line manifest, as the build does
"$SRC/tools/gpufw" convert --vendor amd --package strix-amdgpu --install-dir amdgpu "$SH/devices.manifest" > "$T/gpufw-gen.json" && cp "$T/gpufw-gen.json" "$T/st/usr/local/share/gpufw/manifests/amdgpu.json"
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
cp "$BUILD/stage/usr/local/share/gpufw/manifests/amdgpu.json" "$T/st/usr/local/share/gpufw/manifests/amdgpu.json"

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
t "modules load dependencies first" same "$LOADS" "dmabuf.ko drm.ko ttm.ko amdgpu.ko "
t "the panel is reported lit" has "panel is lit"
inst; XENV="FAKE_LOADED=amdgpu"; run load
t "an already loaded driver is not loaded again" notinlog "kldload"
inst; run --dry-run load
t "load --dry-run succeeds without root" rc 0
t "load --dry-run prints the plan" has "load plan"
t "load --dry-run says what it would do" has "would kldload dmabuf drm ttm amdgpu"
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
for damage in missing empty partial altered; do
	inst
	profile=$ROOT/boot/loader.conf.d/strix-amdgpu.conf
	case $damage in
	missing) rm "$profile" ;;
	empty) : > "$profile" ;;
	partial) sed '/dcdebugmask/d' "$profile" > "$T/profile"; cp "$T/profile" "$profile" ;;
	altered) sed 's/0xc10/0x0/' "$profile" > "$T/profile"; cp "$T/profile" "$profile" ;;
	esac
	run load
	t "$damage loader settings refused" rc 3
	t "$damage loader settings prevent load" notinlog kldload
done
inst; printf 'compat.linuxkpi.amdgpu_dcdebugmask="0x0"\n' > "$T/kenv.wrong"; XENV="FAKE_KENV=$T/kenv.wrong"; run load
t "a loader tunable not in force in the kernel: refused (3)" rc 3
t "the refusal names the knob and both values" has "amdgpu_dcdebugmask=0x0, the install needs 0xc10"
t "a loader tunable not in force: nothing was loaded" notinlog "kldload"
inst; : > "$T/kenv.empty"; XENV="FAKE_KENV=$T/kenv.empty"; run load
t "a loader tunable missing from the kernel environment: refused (3)" rc 3
t "the refusal says the knob is unset" has "(unset)"
t "a loader tunable missing: nothing was loaded" notinlog "kldload"
inst; XENV="FAKE_KENV=$T/kenv.wrong"; run --dry-run load
t "load --dry-run does not read the kernel environment" rc 0
inst; XENV="FAKE_KLDLOAD_FAIL=amdgpu"; run load
t "a failing kldload: load fails (1)" rc 1
t "a failing kldload: the loaded dependencies are unloaded in reverse order" same "$(grep '^kldunload' "$T/fake.log" | tr '\n' ' ')" "kldunload ttm kldunload drm kldunload dmabuf "
t "a failing kldload: the console says the module did not load" grep -q "module did not load" "$T/console"
t "a failing kldload: no panel check ran" hasnt "panel is lit"
inst; XENV="FAKE_KLDLOAD_FAIL=drm"; run load
t "a dependency that fails to load: only what was loaded is unloaded" same "$(grep '^kldunload' "$T/fake.log" | tr '\n' ' ')" "kldunload dmabuf "
t "a dependency that fails to load: amdgpu is never tried" notinlog "amdgpu.ko"
inst; XENV="FAKE_KLDLOAD_FAIL=ttm"; run load
t "ttm failing after drm: drm and dmabuf are unloaded, newest first" same "$(grep '^kldunload' "$T/fake.log" | tr '\n' ' ')" "kldunload drm kldunload dmabuf "

echo "== 5. panel.dmesg: the panel decision from dmesg and sysctl"
inst
run load
t "panel: lit (0)" rc 0
t "panel: the evidence was kept" grep -q "Initialized amdgpu" "$ROOT/$S/panel.evidence"
t "panel: the connector is reported" has "connector:"
inst; XENV="FAKE_SYSCTL=$SC_NOCONN"; run load
t "panel: the console on the amdgpu frame buffer without a connected connector is not lit: dark (1)" rc 1
t "panel dark (console only): says no connector reports connected" has "no connector reports connected"
inst; XENV="FAKE_DMESG=$T/dm.noconsole"; grep -v "frame buffer" "$DM_GOOD" > "$T/dm.noconsole"; run load
t "panel: lit when only the sysctl connector shows" rc 0
inst; XENV="FAKE_DMESG=$T/dm.nofb FAKE_SYSCTL=$SC_NOCONN"; grep -v "frame buffer" "$DM_GOOD" > "$T/dm.nofb"; run load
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
inst; XENV="FAKE_DMESG=$T/dm.other"; echo "nothing about the gpu here" > "$T/dm.other"; run load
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

echo "== 7. panel: backlight, a late connector, unreadable evidence"
inst; run load
t "lit: the backlight is reported" has "backlight: amdgpu_bl0 brightness 50"
t "lit: the evidence records the backlight" grep -q "^backlight ok amdgpu_bl0 50" "$ROOT/$S/panel.evidence"
inst; XENV="STRIX_BACKLIGHT_DIR=$T/nobl"; run load
t "no backlight device: unknown with a connected connector (0)" rc 0
t "no backlight device: says so" has "no amdgpu backlight evidence"
t "no backlight device: never claims the panel is lit" hasnt "panel is lit"
inst; XENV="FAKE_BRIGHTNESS=0"; run load
t "a backlight at brightness 0: dark (1)" rc 1
t "a backlight at brightness 0: says so" has "reads brightness 0"
inst; XENV="FAKE_BACKLIGHT_FAIL=1"; run load
t "an unreadable backlight is unknown, never dark (0)" rc 0
t "an unreadable backlight: says unknown" has "could not be confirmed"
t "an unreadable backlight: not the dark message" hasnt "did not light"
t "an unreadable backlight: not reported lit" hasnt "panel is lit"
inst; XENV="FAKE_SYSCTL=$SC_GOOD FAKE_LATE_AFTER=1 STRIX_PANEL_CONNECTOR_WAIT=3"; run load
t "a connector that appears late is waited for: lit (0)" rc 0
t "a late connector: reported lit" has "panel is lit"
inst; XENV="FAKE_SYSCTL=$SC_GOOD FAKE_LATE_AFTER=1 STRIX_PANEL_CONNECTOR_WAIT=0"; run load
t "no wait for a connector (0 s): dark when it is not there yet (1)" rc 1
t "no wait: says how long it waited" has "waited 0s"
inst; XENV="STRIX_PANEL_CONNECTOR_WAIT=abc"; run load
t "panel connector wait: not a number is a usage error (2)" rc 2
t "panel connector wait: refused before anything loads" notinlog "kldload"
inst; XENV="STRIX_PANEL_CONNECTOR_WAIT=301"; run load
t "panel connector wait: above its range is a usage error (2)" rc 2
t "panel connector wait: the message names the range" has "from 0 to 300"
inst; XENV="STRIX_PANEL_CONNECTOR_WAIT=-1"; run load
t "panel connector wait: below its range is a usage error (2)" rc 2
inst; XENV="FAKE_DMESG_FAIL=1"; run load
t "dmesg that cannot be read is unknown, never dark (0)" rc 0
t "dmesg unreadable: says unknown" has "could not be confirmed"
t "dmesg unreadable: not the dark message" hasnt "did not light"
t "dmesg unreadable: says the buffer could not be read" has "could not be read"
inst; XENV="FAKE_DMESG=$T/empty"; run load
t "an empty dmesg is unknown, never dark (0)" rc 0
t "an empty dmesg: not the dark message" hasnt "did not light"
inst; XENV="FAKE_SYSCTL_FAIL=1"; run load
t "a sysctl tree that cannot be read is unknown (0)" rc 0
t "sysctl unreadable: says unknown" has "could not be confirmed"
inst; XENV="FAKE_SYSCTL=$T/empty"; run load
t "an empty sysctl tree is unknown (0)" rc 0
inst; XENV="FAKE_DMESG_FAIL=1 FAKE_SYSCTL=$SC_NOCONN"; run load
t "unreadable dmesg plus no connector stays unknown (0)" rc 0

echo "== 7c. panel: external connectors are judged by connector status and modeset, not a backlight"
# Boot C is the base: an RX 7600 (discrete), HDMI-A-1 connected, a framebuffer modeset, no backlight device.
# hdmi-driven.dmesg and hdmi-connected.sysctl are that boot's lines; every variant is made from them here.
# the captured display core reports DCN 3.2.1; the installed chip here is the Strix (DCN 3.5), so the display core line is the one the Strix table expects
PX=$T/panelfx; mkdir -p "$PX"; cp "$SRC"/tests/fixtures/panel/* "$PX/"; sed -i.orig "s/initialized on DCN 3.2.1/initialized on DCN 3.5.0/" "$PX/hdmi-driven.dmesg"
sysctl_of() { { echo "kern.ostype: FreeBSD"; for _c in "$@"; do echo "sys.class.drm.card0-${_c%=*}.status: ${_c#*=}"; done; } ; }
sysctl_of HDMI-A-1=connected DP-1=disconnected > "$T/sc.hdmi-dp-off"
sysctl_of HDMI-A-1=disconnected DP-1=connected > "$T/sc.dp-on"
sysctl_of HDMI-A-1=connected DP-1=connected > "$T/sc.two-on"
sysctl_of HDMI-A-1=disconnected DP-1=disconnected DP-2=disconnected > "$T/sc.none-on"
sysctl_of eDP-1=connected HDMI-A-1=disconnected > "$T/sc.edp-on"
sysctl_of eDP-1=disconnected HDMI-A-1=connected > "$T/sc.edp-off-hdmi-on"
sysctl_of eDP-1=disconnected HDMI-A-1=disconnected > "$T/sc.edp-off-none"
sysctl_of eDP-1=connected HDMI-A-1=connected > "$T/sc.edp-on-hdmi-on"
grep -v -E 'Replacing driver|FB_INFO|^height=|^pbase=|^name=drmn0 id=amdgpudrmfb' "$PX/hdmi-driven.dmesg" > "$T/dm.notdriven"
{ cat "$PX/hdmi-driven.dmesg"; echo "drmn0: amdgpu_device_ip_init failed"; } > "$T/dm.fail7c"
grep -v -E 'FB_INFO|^height=|^pbase=|^name=drmn0 id=amdgpudrmfb' "$PX/hdmi-driven.dmesg" > "$T/dm.vtonly"   # another driver's console takeover, no amdgpu frame buffer
rm -rf "${T:?}/nobl"; mkdir "$T/nobl"   # no backlight node, whatever an earlier section left
EXT="STRIX_BACKLIGHT_DIR=$T/nobl"
t "the modeset-free dmesg keeps the attach lines" grep -q "Initialized amdgpu" "$T/dm.notdriven"
t "the modeset-free dmesg has no modeset line" sh -c "! grep -E 'Replacing driver|FB_INFO|amdgpudrmfb' '$T/dm.notdriven'"
t "the generated HDMI-connected sysctl is the boot C record" same "$(sysctl_of HDMI-A-1=connected)" "$(cat "$PX/hdmi-connected.sysctl")"
# the boot C record: connected and driven, no backlight
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "boot C: external only, connected and driven: lit (0)" rc 0
t "boot C: reported lit" has "panel is lit"
t "boot C: no backlight complaint" hasnt "no backlight device"
t "boot C: the connector is named with its status" has "connector: HDMI-A-1 connected driven"
t "boot C: the evidence names the connector" grep -q "^connector HDMI-A-1 connected driven$" "$ROOT/$S/panel.evidence"
t "boot C: the evidence keeps the modeset line" grep -q 'Replacing driver "efifb" with new "drmfb"' "$ROOT/$S/panel.evidence"
t "boot C: no boot guard is left" absent "$ROOT/$GF"
# every connector the sysctl tree lists is reported with its own status
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.hdmi-dp-off"; run load
t "HDMI connected, DP not: lit (0)" rc 0
t "HDMI connected, DP not: the disconnected one is reported as disconnected" grep -q "^connector DP-1 disconnected$" "$ROOT/$S/panel.evidence"
t "HDMI connected, DP not: the connected one is driven" grep -q "^connector HDMI-A-1 connected driven$" "$ROOT/$S/panel.evidence"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.dp-on"; run load
t "a DisplayPort connector alone is judged the same way: lit (0)" rc 0
t "a DisplayPort connector alone: driven, named" has "connector: DP-1 connected driven"
t "a DisplayPort connector alone: the HDMI one is disconnected" grep -q "^connector HDMI-A-1 disconnected$" "$ROOT/$S/panel.evidence"
# the kernel messages name no connector for a mode set: every connected external connector shares it (documented)
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.two-on"; run load
t "two connected external connectors, a modeset: lit (0)" rc 0
t "two connected: the first is listed, with the shared modeset said" has "connector: HDMI-A-1 connected driven (one mode set for several connectors; the kernel messages name none)"
t "two connected: the second is listed the same way" has "connector: DP-1 connected driven (one mode set for several connectors; the kernel messages name none)"
t "two connected: the evidence says driven-shared, not driven" grep -q "^connector DP-1 connected driven-shared$" "$ROOT/$S/panel.evidence"
inst; XENV="$EXT FAKE_DMESG=$T/dm.notdriven FAKE_SYSCTL=$T/sc.two-on"; run load
t "two connected external connectors, no modeset: dark (1)" rc 1
t "two connected, no modeset: the first is named" has "HDMI-A-1 is connected but nothing is driven on it"
t "two connected, no modeset: the second is named" has "DP-1 is connected but nothing is driven on it"
t "two connected, no modeset: both evidence lines say not-driven" sh -c "grep -q '^connector HDMI-A-1 connected not-driven$' '$ROOT/$S/panel.evidence' && grep -q '^connector DP-1 connected not-driven$' '$ROOT/$S/panel.evidence'"
# nothing connected: no display, not a driver failure
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.none-on"; run load
t "external only, nothing connected: not a failure (0)" rc 0
t "no display: says no display is connected" has "no display is connected"
t "no display: never claims the panel is lit" hasnt "panel is lit"
t "no display: not the dark message" hasnt "did not light"
t "no display: the connectors are listed with their status" grep -q "^connector DP-1 disconnected$" "$ROOT/$S/panel.evidence"
t "no display: no boot guard is left" absent "$ROOT/$GF"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$SC_NOCONN"; run load
t "no connector listed at all: dark, as before (1)" rc 1
t "no connector listed: says no connector reports connected" has "no connector reports connected"
t "no connector listed: a boot guard is recorded" grep -q '^state=dark$' "$ROOT/$GF"
t "no connector listed: never no display" hasnt "no display is connected"
# connected but not driven: dark
inst; XENV="$EXT FAKE_DMESG=$T/dm.notdriven FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "connected but not driven: dark (1)" rc 1
t "connected but not driven: names the connector and says nothing is driven" has "HDMI-A-1 is connected but nothing is driven on it"
t "connected but not driven: says no picture was sent and how long it waited" has "no picture was sent to it; no mode was set in 1s"
t "connected but not driven: the console has the way back" grep -q "strix-amdgpu uninstall && shutdown -r now" "$T/console"
t "connected but not driven: not claimed lit" hasnt "panel is lit"
t "connected but not driven: the evidence says not driven" grep -q "^connector HDMI-A-1 connected not-driven$" "$ROOT/$S/panel.evidence"
t "connected but not driven: the guard says dark" grep -q '^state=dark$' "$ROOT/$GF"
# only amdgpu's own frame buffer counts: another driver's console takeover is not amdgpu driving the connector
inst; XENV="$EXT FAKE_DMESG=$T/dm.vtonly FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "a console takeover with no amdgpu frame buffer: dark (1)" rc 1
t "a console takeover with no amdgpu frame buffer: nothing is driven" has "HDMI-A-1 is connected but nothing is driven on it"
t "a console takeover with no amdgpu frame buffer: never lit" hasnt "panel is lit"
# a modeset printed while the check waits is waited for
inst; XENV="$EXT FAKE_DMESG=$T/dm.notdriven FAKE_DMESG_LATE=$PX/hdmi-driven.dmesg FAKE_DMESG_LATE_AFTER=2 STRIX_PANEL_CONNECTOR_WAIT=5 FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "a modeset that arrives while waiting: lit (0)" rc 0
t "a modeset that arrives while waiting: reported driven" has "connector: HDMI-A-1 connected driven"
inst; XENV="$EXT FAKE_DMESG=$T/dm.notdriven FAKE_DMESG_LATE=$PX/hdmi-driven.dmesg FAKE_DMESG_LATE_AFTER=2 STRIX_PANEL_CONNECTOR_WAIT=0 FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "no wait (0 s): a modeset that arrives later is too late: dark (1)" rc 1
# listed external connectors, all disconnected: no display, whatever backlight another device has
inst; XENV="FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.none-on"; run load
t "external connectors all disconnected, an unrelated backlight node: no display (0)" rc 0
t "external connectors all disconnected, an unrelated backlight node: says no display is connected" has "no display is connected"
t "external connectors all disconnected, an unrelated backlight node: no boot guard" absent "$ROOT/$GF"
# a driver failure is dark with or without a display, and never lit
inst; XENV="$EXT FAKE_DMESG=$T/dm.fail7c FAKE_SYSCTL=$T/sc.none-on"; run load
t "no display but the driver failed: dark (1)" rc 1
t "no display but the driver failed: quotes the failure" has "amdgpu_device_ip_init failed"
t "no display but the driver failed: never lit" hasnt "panel is lit"
t "no display but the driver failed: not reported as no display" hasnt "no display is connected"
inst; XENV="$EXT FAKE_DMESG=$T/dm.fail7c FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "a driver failure with a connected, modeset connector: dark (1)" rc 1
t "a driver failure with a connected, modeset connector: never lit" hasnt "panel is lit"
# the laptop: a connected eDP or LVDS connector keeps the backlight check
inst; XENV="FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-on"; run load
t "internal eDP panel with a backlight: lit (0)" rc 0
t "internal eDP panel: the backlight is reported" has "backlight: amdgpu_bl0 brightness 50"
t "internal eDP panel: the connector is reported" has "connector: eDP-1 connected"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-on"; run load
t "internal eDP panel without a backlight: unknown (0)" rc 0
t "internal eDP panel without a backlight: says so" has "no amdgpu backlight evidence"
inst; XENV="FAKE_BRIGHTNESS=0 FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-on"; run load
t "internal eDP panel at brightness 0: dark (1)" rc 1
t "internal eDP panel at brightness 0: says so" has "reads brightness 0"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-on-hdmi-on"; run load
t "eDP and HDMI both connected: unknown without a backlight (0)" rc 0
t "eDP and HDMI both connected: says the backlight is missing" has "no amdgpu backlight evidence"
t "eDP and HDMI both connected: never lit" hasnt "panel is lit"
# LVDS is a built-in panel too
sysctl_of LVDS-1=connected HDMI-A-1=disconnected > "$T/sc.lvds-on"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.lvds-on"; run load
t "internal LVDS panel without a backlight: unknown (0)" rc 0
t "internal LVDS panel without a backlight: says so" has "no amdgpu backlight evidence"
inst; XENV="FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.lvds-on"; run load
t "internal LVDS panel with a backlight: lit (0)" rc 0
# a closed lid: the eDP is listed but disconnected, the external display decides
inst; XENV="FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-off-hdmi-on"; run load
t "eDP disconnected, HDMI connected and driven: lit (0)" rc 0
t "eDP disconnected, HDMI driven: the HDMI connector is driven" has "connector: HDMI-A-1 connected driven"
t "eDP disconnected, HDMI driven: no backlight line" hasnt "backlight:"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-off-hdmi-on"; run load
t "eDP disconnected, HDMI driven, no backlight device at all: lit (0)" rc 0
t "eDP disconnected, HDMI driven, no backlight device: no boot guard" absent "$ROOT/$GF"
inst; XENV="FAKE_DMESG=$T/dm.notdriven FAKE_SYSCTL=$T/sc.edp-off-hdmi-on"; run load
t "eDP disconnected, HDMI connected but not driven: dark (1)" rc 1
inst; XENV="FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL=$T/sc.edp-off-none"; run load
t "eDP listed but disconnected, nothing else connected: dark (1), as a panel the driver did not detect looks the same as a closed lid" rc 1
t "eDP disconnected, nothing else: says no connector reports connected" has "no connector reports connected"
t "eDP disconnected, nothing else: a boot guard is recorded" grep -q '^state=dark$' "$ROOT/$GF"
t "eDP disconnected, nothing else: never no display" hasnt "no display is connected"
# the unreadable cases stay unknown for an external-only machine too
inst; XENV="$EXT FAKE_DMESG_FAIL=1 FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "external only, dmesg unreadable: unknown (0)" rc 0
t "external only, dmesg unreadable: says unknown" has "could not be confirmed"
t "external only, dmesg unreadable: never lit" hasnt "panel is lit"
inst; XENV="$EXT FAKE_DMESG=$PX/hdmi-driven.dmesg FAKE_SYSCTL_FAIL=1"; run load
t "external only, sysctl unreadable: unknown (0)" rc 0
t "external only, sysctl unreadable: says unknown" has "could not be confirmed"
t "external only, sysctl unreadable: not the no-display message" hasnt "no display is connected"

echo "== 8. the boot guard: a dark panel or a failed load is not retried at the next boot"
inst; XENV="FAKE_SYSCTL=$SC_NOCONN"; run load
t "a dark panel: load fails (1)" rc 1
t "a dark panel: the guard is recorded in the state directory" exists "$ROOT/$GF"
t "a dark panel: the guard says dark" grep -q '^state=dark$' "$ROOT/$GF"
t "a dark panel: the guard keeps the reason" grep -q 'no connector reports connected' "$ROOT/$GF"
: > "$T/fake.log"; : > "$T/console"; XENV=; run --auto load
t "the next boot (--auto) skips the load without failing (0)" rc 0
t "the skip loads nothing" notinlog "kldload"
t "the skip prints why" has "NOT loaded at boot"
t "the skip names the dark panel and its reason" has "dark panel"
t "the skip says how to retry" has "strix-amdgpu load"
t "the skip tells the console too" grep -q "NOT loaded at boot" "$T/console"
t "the guard stays after a skip" exists "$ROOT/$GF"
: > "$T/fake.log"; run hook vendor 0x1002 device 0x150e class 0x030000
t "the devd hook skips too (0)" rc 0
t "the devd hook loads nothing under a guard" notinlog "kldload"
: > "$T/fake.log"; run load
t "a plain load is the retry: it ignores the guard (0)" rc 0
t "the retry loads the driver" inlog "kldload"
t "a lit panel clears the guard" absent "$ROOT/$GF"
: > "$T/fake.log"; run --auto load
t "after a confirmed boot the next boot loads again (0)" rc 0
t "the next boot loads the driver or finds it loaded" has "panel is lit"
t "no guard is left behind after a good boot" absent "$ROOT/$GF"
inst; XENV="FAKE_KLDLOAD_FAIL=amdgpu"; run load
t "a failed load: fails (1)" rc 1
t "a failed load: the guard says failed" grep -q '^state=failed$' "$ROOT/$GF"
: > "$T/fake.log"; XENV=; run --auto load
t "a failed attach is not retried at the next boot (0)" rc 0
t "a failed attach: nothing loaded" notinlog "kldload"
t "a failed attach: says why" has "could not load amdgpu"
inst; XENV="FAKE_BACKLIGHT_FAIL=1"; run load
t "an unconfirmed panel: the guard says unconfirmed" grep -q '^state=unconfirmed$' "$ROOT/$GF"
t "an unconfirmed panel: says how to confirm" has "strix-amdgpu load"
: > "$T/fake.log"; XENV=; run --auto load
t "an unconfirmed panel is not auto loaded again (0)" rc 0
t "an unconfirmed panel: nothing loaded" notinlog "kldload"
inst; printf 'state=loading\nreason=amdgpu was being loaded\ntime=2026-01-01T00:00:00Z\n' > "$ROOT/$GF"
: > "$T/fake.log"; run --auto load
t "a load that never finished (hang, power loss) blocks the next boot (0)" rc 0
t "a load that never finished: nothing loaded" notinlog "kldload"
t "a load that never finished: says so" has "never finished"
inst; : > "$T/fake.log"; run --auto load
t "no guard: a boot-time load loads (0)" rc 0
t "no guard: the driver loaded" inlog "kldload"
t "no guard: lit leaves no guard" absent "$ROOT/$GF"
inst; XENV="FAKE_SYSCTL=$SC_NOCONN"; run --dry-run load
t "load --dry-run writes no guard" absent "$ROOT/$GF"
inst; XENV="FAKE_SYSCTL=$SC_NOCONN"; run load; XENV=; run uninstall
t "uninstall removes the guard" absent "$ROOT/$GF"
t "uninstall leaves no state directory" absent "$ROOT/$S"
t "the rc script boot load is a guarded one" grep -q 'attach --auto' "$SRC/rc.d/strix_amdgpu"
t "the man page documents the boot guard" grep -q 'BOOT GUARD' "$SRC/man/strix-amdgpu.8"
t "the README documents the boot guard" grep -q 'boot guard' "$SRC/README.md"

echo "== 9. tunables: refused when no GPU or no table row matches"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run tunables
t "no supported GPU: tunables refuses (3)" rc 3
t "no supported GPU: says so" has "no supported GPU"
t "no supported GPU: prints no knob or value" hasnt "amdgpu_dcdebugmask"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run --json tunables
t "no supported GPU: tunables --json refuses (3)" rc 3
t "no supported GPU: tunables --json prints no chip or knobs" hasnt '"knobs"'
inst; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run tunables
t "installed once, GPU now absent: refused (3), not the recorded chip's values" rc 3
t "installed once, GPU absent: prints no values" hasnt "0xc10"
cp "$SH/tunables.table" "$T/tunables.keep"; grep -v '^first strix ' "$T/tunables.keep" > "$SH/tunables.table"
newroot; run tunables
t "a GPU whose chip has no table row: refused (3)" rc 3
t "a chip without a row: names the chip and says the table lacks it" has "has no row"
t "a chip without a row: no empty value is printed" hasnt "amdgpu_runpm ="
newroot; run --json tunables
t "a chip without a row: --json refuses (3)" rc 3
cp "$T/tunables.keep" "$SH/tunables.table"
newroot; run tunables
t "tunables with a matching GPU and row (0)" rc 0
t "tunables: shows the first-light value" has "amdgpu_dcdebugmask = 0xc10"
t "tunables: lists the runtime settings" has "an integer from 0 to 300 (default 30)"
run --json tunables
t "tunables --json: the runtime settings are listed" has '"env":"STRIX_PANEL_CONNECTOR_WAIT","description":"seconds to wait for a connector and the backlight after the display core is up","range":{"min":0,"max":300},"default":30,"value":1'
XENV="STRIX_PANEL_CONNECTOR_WAIT=45"; run tunables
t "tunables shows the value in force" has "STRIX_PANEL_CONNECTOR_WAIT = 45"
echo 'runtime panel_wait range 0 999 default 5000' >> "$SH/tunables.table"
newroot; run install
t "a runtime default outside its range makes the table broken (1)" rc 1
t "that refusal names the table" has "tunables table is broken"
cp "$T/tunables.good" "$SH/tunables.table"

echo "== 10. load --dry-run mirrors a real load"
inst; XENV="FAKE_LOADED=dmabuf,ttm"; run --dry-run load
t "dry run with two modules loaded: succeeds (0)" rc 0
t "dry run: would load only what is not loaded" has "would kldload drm amdgpu"
t "dry run: does not list a loaded module as to be loaded" hasnt "would kldload dmabuf"
t "dry run: names the modules it skips" has "already loaded, skipped: dmabuf ttm"
t "dry run: loads nothing" notinlog "kldload"
: > "$T/fake.log"; run load
t "the real load loads exactly what the dry run listed" same "$(grep '^kldload' "$T/fake.log" | sed 's|.*/||' | tr '\n' ' ')" "drm.ko amdgpu.ko "
inst; XENV="FAKE_LOADED=amdgpu"; run --dry-run load
t "dry run with amdgpu loaded: succeeds (0)" rc 0
t "dry run with amdgpu loaded: would load nothing" has "already loaded; would load nothing"
t "dry run with amdgpu loaded: no would-kldload line" hasnt "would kldload"
inst; XENV="FAKE_KLDLOAD_FAIL=amdgpu FAKE_KLDUNLOAD_FAIL=drm"; run load
t "a failed kldunload during cleanup is reported, not swallowed" has "could not unload drm"
t "cleanup still tries the other modules" inlog "kldunload ttm"

echo "== 11. gen-manifest: the url template must carry @COMMIT@"
rm -f "$T/gen4.manifest"; OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$T/other/@NAME@" --out "$T/gen4.manifest" 2>&1); RC=$?
t "a template without @COMMIT@ is refused (2)" rc 2
t "a template without @COMMIT@: says why" has "@COMMIT@"
t "a template without @COMMIT@: writes nothing" absent "$T/gen4.manifest"
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "file://$T/other/@COMMIT@" 2>&1); RC=$?
t "a template without @NAME@ is still refused (2)" rc 2
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --from-dir "$T/other" 2>&1); RC=$?
t "the default template (it carries both) is accepted (0)" rc 0
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --from-dir "$T/other" --url-template "file://$T/other/@NAME@" 2>&1); RC=$?
t "a template without @COMMIT@ is refused with --from-dir too (2)" rc 2

echo "== 12. reproducible builds: the work directory does not reach the modules"
mkdir -p "$T/tmpA" "$T/tmpB"
newroot; XENV="TMPDIR=$T/tmpA"; run build --out "$T/oA"
t "build A succeeds" rc 0
newroot; XENV="TMPDIR=$T/tmpB"; run build --out "$T/oB"
t "build B (another work directory) succeeds" rc 0
for m in amdgpu drm ttm dmabuf; do t "two builds of one tree give the same $m.ko" same "$(sha "$T/oA/$m.ko")" "$(sha "$T/oB/$m.ko")"; done
t "no module holds the work directory path" sh -c "! grep -aq '$T/tmp' $T/oA/amdgpu.ko $T/oB/drm.ko"
t "the compiler is told to map the build paths (-ffile-prefix-map)" inlog "-ffile-prefix-map="
t "the compiler is told to map the build paths (-fdebug-prefix-map)" inlog "-fdebug-prefix-map="
t "the object directory is mapped" grep -aq "obj=/obj" "$T/oA/amdgpu.ko"
t "the module sha256 in build.json is the same for both builds" same "$(sed 's/.*"name":"amdgpu.ko","size":[0-9]*,"sha256":"\([0-9a-f]*\)".*/\1/' "$T/oA/build.json")" "$(sed 's/.*"name":"amdgpu.ko","size":[0-9]*,"sha256":"\([0-9a-f]*\)".*/\1/' "$T/oB/build.json")"
mkdir -p "$T/tmp sp"; newroot
OUT=$(env $HARN PATH="$T/fb:$PATH" STRIX_ROOT=$ROOT TMPDIR="$T/tmp sp" timeout 120 "$TOOL" build --out "$T/oC" 2>&1); RC=$?
t "a work directory with odd characters is refused (2)" rc 2
t "that refusal says why" has "characters outside"

echo "== 13. second review: guard write failure, check failure, runtime table, JSON, copy"
inst; mkdir "$ROOT/$S/boot-guard.new"; run load
t "a boot guard that cannot be recorded stops the load (1)" rc 1
t "a boot guard that cannot be recorded: nothing loaded" notinlog "kldload"
t "a boot guard that cannot be recorded: says so on the console" grep -q "boot guard could not be recorded" "$T/console"
inst; mv "$SH/panel.markers" "$T/panel.markers.keep"; run load; mv "$T/panel.markers.keep" "$SH/panel.markers"
t "a panel check that cannot run fails the load (1)" rc 1
t "a panel check that cannot run leaves the guard unconfirmed, not loading" grep -q '^state=unconfirmed$' "$ROOT/$GF"
: > "$T/fake.log"; XENV=; run --auto load
t "the next boot does not say the load never finished" hasnt "never finished"
t "the next boot does not load" notinlog "kldload"
inst; XENV="STRIX_PANEL_CONNECTOR_WAIT="; run load
t "a set but empty panel connector wait is refused (2)" rc 2
t "the empty wait: the message names the range" has "from 0 to 300"
inst; XENV="STRIX_PANEL_CONNECTOR_WAIT=030"; run --json tunables
t "a value with a leading zero is emitted as a canonical JSON number" has '"value":30}'
t "a leading zero is not read as octal" hasnt '"value":24'
XENV="STRIX_PANEL_CONNECTOR_WAIT=301"; run --json tunables
t "an invalid runtime setting: tunables --json refuses (2)" rc 2
t "an invalid runtime setting: no half-written JSON" hasnt '"knobs"'
inst; echo 'first navi33 compat.linuxkpi.amdgpu_dcdebugmask 0x4' >> "$SH/tunables.table"; XENV=; run load
t "a broken loader row of another chip does not break the panel check (0)" rc 0
t "the healthy panel still reports lit" has "panel is lit"
cp "$T/tunables.good" "$SH/tunables.table"
grep -v '^runtime panel_wait ' "$T/tunables.good" > "$SH/tunables.table"; newroot; run install
t "a table without the panel_wait row is broken (1)" rc 1
t "a table without a required row: nothing installed" absent "$ROOT/boot"
echo 'runtime panel_bogus range 0 1 default 0' >> "$T/tunables.good"; cp "$T/tunables.good" "$SH/tunables.table"; newroot; run install
t "a table with a runtime row nothing consumes is broken (1)" rc 1
cp "$T/tunables.keep" "$SH/tunables.table"; cp "$T/tunables.keep" "$T/tunables.good"
inst; XENV="FAKE_BACKLIGHT_FAIL=1"; run load
t "unknown: the console has the message" grep -q "could not be confirmed" "$T/console"
t "unknown: the text does not end mid-sentence" hasnt "panel.;"
inst; XENV="FAKE_DMESG=$T/dm.esc"; { cat "$DM_GOOD"; printf 'drmn0: amdgpu_device_ip_init failed \033[2J\007bell\n'; } > "$T/dm.esc"; : > "$T/console"; run load
t "a dmesg line with control characters: still refused (1)" rc 1
t "control characters: none reach the console" sh -c '! LC_ALL=C grep -q "$(printf "[\\001-\\010\\013-\\037]")" "$1"' x "$T/console"
t "control characters: the readable text still does" grep -q "amdgpu_device_ip_init failed" "$T/console"
inst; XENV="FAKE_SYSCTL=$SC_NOCONN"; run load
t "dark: the console says the next boot will not load amdgpu" grep -q "next boot will not load amdgpu" "$T/console"
: > "$T/console"; XENV=; run --auto load
t "the skip says retrying may leave the panel dark again" grep -q "dark again" "$T/console"
run tunables
t "tunables says what each runtime setting waits for" has "wait for the driver to attach"
run --json tunables
t "tunables --json carries the description" has '"description":"seconds to wait for a connector and the backlight'
OUT=$(sh "$SRC/tools/gen-manifest.sh" --commit $COMMIT --manifest "$T/mock.manifest" --url-template "https://cdn.example/fw/@NAME@#@COMMIT@" 2>&1); RC=$?
t "a template whose @COMMIT@ is only in the fragment is refused (2)" rc 2

echo "== 7. next-round review items: guard order, octal masks, root spelling, dmesg scope, signed index"
# a refused load leaves no guard behind and a real load syncs the guard before kldload
newroot; inst; XENV="FAKE_KLDLOAD_FAIL=@none@"; rm -f "$ROOT/$B/drm.ko"; run load
t "kld_check refusal (module gone): refused (3)" rc 3
t "kld_check refusal: no boot guard was left" absent "$ROOT/$S/boot-guard"
t "kld_check refusal: nothing was loaded" notinlog "kldload "
inst; XENV=; run load
t "a normal load still works after the reorder (0)" rc 0
# the guard is flushed before the first kldload: the order in the fake log, and a mutated tool that can fail it
sync_first() { awk '/^sync$/ && !k { s = 1 } /^kldload / { k = 1; if (!s) bad = 1 } END { exit !(s && !bad && k) }' "$T/fake.log"; }
t "sync is logged before the first kldload" sync_first
cp -R "$T/st" "$T/stm"; sed -i '' '/command -v sync/d' "$T/stm/usr/local/sbin/strix-amdgpu"
t "the mutation really removed the sync call" sh -c '! grep -q "command -v sync" "$1"' x "$T/stm/usr/local/sbin/strix-amdgpu"
inst; TOOL_SAVE=$TOOL; TOOL=$T/stm/usr/local/sbin/strix-amdgpu; XENV=; run load; TOOL=$TOOL_SAVE
t "mutated tool (no sync) still loads (0)" rc 0
no_sync_first() { ! sync_first; }
t "mutated tool: the order check FAILS, so the test can catch a removed sync" no_sync_first
rm -rf "$T/stm"
# octal-looking masks
for bad in compat.linuxkpi.amdgpu_dcdebugmask=030 compat.linuxkpi.amdgpu_dcdebugmask=0010 compat.linuxkpi.amdgpu_dcdebugmask=00; do
	newroot; run --tune "$bad" install
	t "leading zero refused: $bad (2)" rc 2
	t "leading zero refused: $bad: says octal" has "leading zeros"
	t "leading zero refused: $bad: nothing installed" absent "$ROOT/boot"
done
newroot; run --tune compat.linuxkpi.amdgpu_dcdebugmask=0 install
t "a plain 0 mask is accepted (0)" rc 0
newroot; run --tune compat.linuxkpi.amdgpu_dcdebugmask=1024 install
t "a decimal mask without leading zeros is accepted (0)" rc 0
# STRIX_ROOT spelled with only slashes is the real system, never a scratch root
OUT=$(LIBEXEC=$T/st/usr/local/libexec/strix-amdgpu SHARE=$SH PROG=x STRIX_ROOT=// sh -c '. "$LIBEXEC/lib.sh"; echo "R=[$R]"' 2>&1)
t "STRIX_ROOT=// is the empty root" has "R=[]"
OUT=$(LIBEXEC=$T/st/usr/local/libexec/strix-amdgpu SHARE=$SH PROG=x STRIX_ROOT=/// sh -c '. "$LIBEXEC/lib.sh"; echo "R=[$R]"' 2>&1)
t "STRIX_ROOT=/// is the empty root" has "R=[]"
OUT=$(LIBEXEC=$T/st/usr/local/libexec/strix-amdgpu SHARE=$SH PROG=x STRIX_ROOT=/a/b// sh -c '. "$LIBEXEC/lib.sh"; echo "R=[$R]"' 2>&1)
t "trailing slashes are stripped from a real root" has "R=[/a/b]"
# dmesg of an earlier attempt in the same boot is not this attempt's
printf '[drm] earlier attempt\ndrmn0: amdgpu_device_ip_init failed\nlast line before this load\n' > "$T/dm.before"
{ cat "$T/dm.before"; cat "$DM_GOOD"; } > "$T/dm.after"
inst; XENV="FAKE_DMESG_BEFORE=$T/dm.before FAKE_DMESG=$T/dm.after"; run load
t "a stale failure before the load mark is ignored: lit (0)" rc 0
t "the stale failure is not reported" hasnt "failure"
{ cat "$T/dm.before"; cat "$DM_GOOD"; echo "drmn0: amdgpu_device_ip_init failed"; } > "$T/dm.after2"
inst; XENV="FAKE_DMESG_BEFORE=$T/dm.before FAKE_DMESG=$T/dm.after2"; run load
t "a failure after the mark still counts: dark (1)" rc 1
printf 'unrelated\n' > "$T/dm.wrapped"
inst; XENV="FAKE_DMESG_BEFORE=$T/dm.wrapped FAKE_DMESG=$T/dm.after2"; run load
t "a mark that wrapped out of the buffer reads the whole buffer: dark (1)" rc 1
# prebuilt index authenticity
KEY=$T/pre.key; PUB=$T/pre.pub
# a good archive for the signature tests
rm -f "$PRE/mk/extra.ko"; for m in amdgpu drm ttm dmabuf; do printf 'ELF prebuilt %s\nLinker: LLD 19.1.0\n' "$m" > "$PRE/mk/$m.ko"; done
tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko
# no key at all: an unsigned index is refused unless the operator overrides on purpose
mk_index; rm -f "$PRE/index.sig"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "no key and no override: unsigned index" 4 "cannot be verified"
t "no key: never built instead" notinlog "make "
t "no key: the next step names the key and the override" has "STRIX_PREBUILT_ALLOW_UNSIGNED"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run build --out "$T/oU"
t "no key: build also refuses (4)" rc 4
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_ALLOW_UNSIGNED=0"; run install
chk_refusal "override set to 0 is not an override" 4 "cannot be verified"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_ALLOW_UNSIGNED=1"; run install
t "the explicit override accepts the unsigned index (0)" rc 0
t "the override says the index is not verified" has "NOT verified"
if command -v openssl >/dev/null 2>&1 && openssl genrsa -out "$KEY" 2048 >/dev/null 2>&1 && openssl rsa -in "$KEY" -pubout -out "$PUB" >/dev/null 2>&1; then
	mk_index; rm -f "$PRE/index.sig"
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$PUB"; run install
	chk_refusal "signed index required but index.sig missing" 4 "no signature"
	t "missing signature: never built instead" notinlog "make "
	openssl dgst -sha256 -sign "$KEY" -out "$PRE/index.sig" "$PRE/index"
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$PUB"; run install
	t "a correctly signed index is used (0)" rc 0
	t "signed index: says prebuilt" has "module (prebuilt)"
	cp "$PRE/mods.tar" "$T/marked.tar"
	echo unmarked > "$PRE/mk/drm.ko"
	tar -cf "$PRE/mods.tar" -C "$PRE/mk" amdgpu.ko drm.ko ttm.ko dmabuf.ko
	mk_index
	openssl dgst -sha256 -sign "$KEY" -out "$PRE/index.sig" "$PRE/index"
	run build --out "$T/oNoLinker"
	t "signed index without linker cannot vouch for unmarked modules" rc 4
	sed 's/$/ linker=lld21/' "$PRE/index" > "$T/declared"; cp "$T/declared" "$PRE/index"
	OUT=$(env STRIX_TEST_HARNESS=1 sh "$SRC/tools/sign-index.sh" --key "$KEY" --pub "$PUB" "$PRE" 2>&1); RC=$?
	t "publisher signs the LLD 21 declaration" rc 0
	run build --out "$T/oDeclared"
	t "signed LLD 21 declaration covers unmarked modules" rc 0
	cp "$T/marked.tar" "$PRE/mods.tar"
	tar -xf "$PRE/mods.tar" -C "$PRE/mk"
	printf 'module %s %s GENERIC 1 %s mods.tar\n' "$ARCH" "$KNEW" "$(sha "$PRE/mods.tar")" > "$PRE/index"
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$PUB"; run install
	chk_refusal "index changed after signing" 4 "failed its signature check"
	t "changed index: never built instead" notinlog "make "
	mk_index; openssl dgst -sha256 -sign "$KEY" -out "$PRE/index.sig" "$PRE/index"; head -c 20 "$PRE/index" > "$PRE/index.cut"; mv "$PRE/index.cut" "$PRE/index"
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$PUB"; run install
	chk_refusal "truncated index" 4 "failed its signature check"
	: > "$PRE/index.sig"
	mk_index
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$PUB"; run install
	chk_refusal "empty signature file" 4 "signature"
	newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$T/nosuch.pub"; run install
	chk_refusal "pinned key file unusable" 4 "failed its signature check"
else
	t "openssl can make a test key" false
fi

echo "== 7b. the shipped signing key and the publish step"
SI() { env STRIX_TEST_HARNESS=1 sh "$SRC/tools/sign-index.sh" "$@"; }
cp "$T/shipped.pub" "$SH/prebuilt.pub"
t "the shipped prebuilt.pub is a valid public key" openssl pkey -pubin -in "$SH/prebuilt.pub" -noout
t "the shipped key is in the repo's firmware directory" cmp -s "$SRC/firmware/prebuilt.pub" "$SH/prebuilt.pub"
TK=$T/other.key; TP=$T/other.pub
openssl genrsa -out "$TK" 2048 >/dev/null 2>&1; openssl rsa -in "$TK" -pubout -out "$TP" >/dev/null 2>&1; chmod 600 "$TK"
nopem() { ! grep -rIlE "BEGIN (RSA |EC |ENCRYPTED )?PRIVATE KEY" "$1" --exclude-dir=.git --exclude-dir=tmp --exclude=test-real-providers.sh | grep -q .; }
t "no private key anywhere in the source tree or the stage" nopem "$SRC"
mkdir -p "$T/pemtree"; printf -- '-----BEGIN %s-----\nxx\n' "PRIVATE KEY" > "$T/pemtree/README.md"
no_nopem() { ! nopem "$T/pemtree"; }
t "the private-key check goes red on a PEM pasted into a README" no_nopem
# the shipped key: its fingerprint (SHA-256 of the DER SubjectPublicKeyInfo) is documented and pinned
FPR=510291ea874f22ed0cf01d91a8f45caa988a96cd16a4e59a8e9cea7859f726c3
fp_of() { openssl pkey -pubin -in "$1" -outform DER 2>/dev/null | openssl dgst -sha256 | awk '{print $NF}'; }
t "the shipped key has the documented fingerprint" same "$(fp_of "$SH/prebuilt.pub")" "$FPR"
t "the man page documents that fingerprint" grep -q "$FPR" "$SRC/man/strix-amdgpu.8"
t "the README documents that fingerprint" grep -q "$FPR" "$SRC/README.md"
cp "$T/other.pub" "$T/swapped.pub"
t "a swapped public key would NOT have the documented fingerprint (the check can go red)" sh -c '[ "$1" != "$2" ]' x "$(fp_of "$T/swapped.pub")" "$FPR"
mk_index; rm -f "$PRE/index.sig"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "shipped key, unsigned index" 4 "no signature"
# a throwaway key stands in for the private key; sign-index.sh is the publish step
OUT=$(SI --key "$TK" --pub "$T/shipped.pub" "$PRE" 2>&1); RC=$?
t "signing with a key that is not the shipped one is refused (1)" rc 1
t "wrong key: says it is not the one the package ships" has "not the one the package ships"
t "wrong key: no signature was written" absent "$PRE/index.sig"
OUT=$(SI --key "$TK" --pub "$TP" "$PRE" 2>&1); RC=$?
t "signing with the matching key works (0)" rc 0
t "the signature verifies against the public key" openssl dgst -sha256 -verify "$TP" -signature "$PRE/index.sig" "$PRE/index"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$TP STRIX_PREBUILT_PUBKEY_OVERRIDE=1"; run install
t "an index signed by the publish step installs (0)" rc 0
t "signed install says prebuilt" has "module (prebuilt)"
printf 'module %s %s GENERIC 1 %s mods.tar\n' "$ARCH" "$KNEW" "$(sha "$PRE/mods.tar")" > "$PRE/index"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$TP STRIX_PREBUILT_PUBKEY_OVERRIDE=1"; run install
chk_refusal "tampered index after the publish step" 4 "failed its signature check"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE"; run install
chk_refusal "index signed by another key than the shipped one" 4 "failed its signature check"
# publish-step refusals
chmod 644 "$TK"; OUT=$(SI --key "$TK" --pub "$TP" "$PRE" 2>&1); RC=$?
t "a group- or world-readable key is refused (1)" rc 1
t "loose key: says the mode" has "must be 600 or 400"
chmod 600 "$TK"
OUT=$(SI --key "$T/nosuch.key" --pub "$TP" "$PRE" 2>&1); RC=$?
t "a missing key is refused (1)" rc 1
t "missing key: says so and what to do" has "does not exist"
OUT=$(SI --key "$TK" --pub "$TP" "$T/nosuchdir" 2>&1); RC=$?
t "a missing directory is refused (1)" rc 1
mkdir -p "$T/emptyidx"; OUT=$(SI --key "$TK" --pub "$TP" "$T/emptyidx" 2>&1); RC=$?
t "a directory with no index is refused (1)" rc 1
t "no index: nothing signed" absent "$T/emptyidx/index.sig"
OUT=$(SI 2>&1); RC=$?
t "no arguments is a usage error (2)" rc 2
OUT=$(SI --bogus x 2>&1); RC=$?
t "an unknown option is a usage error (2)" rc 2
: > "$T/garbage.key"; chmod 600 "$T/garbage.key"
OUT=$(SI --key "$T/garbage.key" --pub "$TP" "$PRE" 2>&1); RC=$?
t "a file that is not a private key is refused (1)" rc 1
# owner: the key must belong to root; outside the harness a key owned by this user is refused
OUT=$(sh "$SRC/tools/sign-index.sh" --key "$TK" --pub "$TP" "$PRE" 2>&1); RC=$?
t "a key not owned by root is refused (1)" rc 1
t "not root: says so and where the key belongs" has "is not owned by root"
# index size: over what the consumer reads is refused
mkdir -p "$T/bigidx"; head -c 65537 /dev/zero | tr '\0' 'a' > "$T/bigidx/index"
OUT=$(SI --key "$TK" --pub "$TP" "$T/bigidx" 2>&1); RC=$?
t "an index over 65536 bytes is refused (1)" rc 1
t "oversize: says the limit" has "at most 65536"
t "oversize: no signature written" absent "$T/bigidx/index.sig"
{ cat "$PRE/index"; n=$(wc -c < "$PRE/index" | tr -d ' '); head -c $((65536 - n - 1)) /dev/zero | tr '\0' '#'; printf '\n'; } > "$T/bigidx/index"
t "the exact-limit index really is 65536 bytes" same "$(wc -c < "$T/bigidx/index" | tr -d ' ')" 65536
OUT=$(SI --key "$TK" --pub "$TP" "$T/bigidx" 2>&1); RC=$?
t "an index of exactly 65536 bytes is signed (0)" rc 0
# index shape: a line that is not module ARCH K IDENT SIZE SHA256 FILE is refused before signing
mkdir -p "$T/shapeidx"
for badline in "garbage" "module a b c 12 nothex mods.tar" "module a b c x $(printf 'a%.0s' $(seq 64)) mods.tar" "module a b c 12 $(printf 'a%.0s' $(seq 64)) bad/name"; do
	printf '%s\n' "$badline" > "$T/shapeidx/index"; rm -f "$T/shapeidx/index.sig"
	OUT=$(SI --key "$TK" --pub "$TP" "$T/shapeidx" 2>&1); RC=$?
	t "a malformed index line is refused (1): $badline" rc 1
	t "malformed index line: says which line" has "line 1 of"
	t "malformed index line: nothing signed" absent "$T/shapeidx/index.sig"
done
# symlinks in the publish directory: the step runs as root, so a planted link must never be followed
symlink_case() { # symlink_case LINKNAME: plant a link at DIR/LINKNAME, run the step, the victim stays untouched
	rm -rf "$T/lnk"; mkdir -p "$T/lnk"; cp "$PRE/index" "$T/lnk/index"; printf 'victim\n' > "$T/victim.txt"
	ln -s "$T/victim.txt" "$T/lnk/$1"
	OUT=$($2 --key "$TK" --pub "$TP" "$T/lnk" 2>&1); RC=$?
}
SIGN_REAL() { SI "$@"; }
symlink_case index.sig.new SIGN_REAL
t "a symlink at index.sig.new is refused (1)" rc 1
t "index.sig.new link: the victim is untouched" same "$(cat "$T/victim.txt")" victim
symlink_case index.sig SIGN_REAL
t "a symlink at index.sig is refused (1)" rc 1
t "index.sig link: the victim is untouched" same "$(cat "$T/victim.txt")" victim
# a directory at index.sig, a symlinked publish directory, a parent others can write: refused, nothing published
rm -rf "$T/lnk"; mkdir -p "$T/lnk/index.sig"; cp "$PRE/index" "$T/lnk/index"
OUT=$(SI --key "$TK" --pub "$TP" "$T/lnk" 2>&1); RC=$?
t "a directory at index.sig is refused (1)" rc 1
t "directory at index.sig: says so" has "is a directory"
t "directory at index.sig: no success message" hasnt "sign-index: signed"
t "directory at index.sig: nothing was written inside it" sh -c '[ -z "$(ls -A "$1/index.sig")" ]' x "$T/lnk"
rm -rf "$T/lnk"; mkdir -p "$T/lnk"; cp "$PRE/index" "$T/lnk/index"; ln -s "$T/lnk" "$T/lnk.link"
OUT=$(SI --key "$TK" --pub "$TP" "$T/lnk.link" 2>&1); RC=$?
t "a publish directory that is a symlink is refused (1)" rc 1
t "symlinked publish directory: says so" has "is a symbolic link"
rm -f "$T/lnk.link"
mkdir -p "$T/wp/lnk"; cp "$PRE/index" "$T/wp/lnk/index"; chmod 777 "$T/wp"
OUT=$(SI --key "$TK" --pub "$TP" "$T/wp/lnk" 2>&1); RC=$?
t "a publish directory whose parent others can write is refused (1)" rc 1
t "writable parent: says the work directory would not be private" has "would not be private"
t "writable parent: no signature published" absent "$T/wp/lnk/index.sig"
chmod 755 "$T/wp"; rm -rf "$T/wp"
# the work is done in a private directory beside the publish directory: nothing is left behind, and the publish
# directory only ever receives the final rename
rm -rf "$T/lnk"; mkdir -p "$T/lnk"; cp "$PRE/index" "$T/lnk/index"
OUT=$(SI --key "$TK" --pub "$TP" "$T/lnk" 2>&1); RC=$?
t "a clean publish directory is signed (0)" rc 0
t "the published signature is a regular file" test -f "$T/lnk/index.sig" -a ! -L "$T/lnk/index.sig"
t "no temporary file is left in the publish directory" sh -c '[ "$(ls -A "$1" | sort | tr "\n" " ")" = "index index.sig " ]' x "$T/lnk"
t "no work directory is left beside it" sh -c '! ls -A "$1" | grep -q "^.sign-index"' x "$T"
# the race: a hook in a stand-in openssl acts while the step runs, as somebody who can write the publish directory would
mkdir -p "$T/racebin"
mkrace() { # mkrace WHEN ACTION: a stand-in openssl that runs ACTION in $RACE_DIR before the first -WHEN call, then the real one
	printf '#!/bin/sh\nreal=%s\nfor a in "$@"; do [ "$a" = "-%s" ] && [ ! -f "$RACE_DIR/.fired" ] && { : > "$RACE_DIR/.fired"; %s; }; done\nexec "$real" "$@"\n' "$(command -v openssl)" "$1" "$2" > "$T/racebin/openssl"; chmod +x "$T/racebin/openssl"
}
race_run() { rm -rf "$T/lnk"; mkdir -p "$T/lnk"; cp "$PRE/index" "$T/lnk/index"; printf 'victim\n' > "$T/victim.txt"; OUT=$(env RACE_DIR="$T/lnk" PATH="$T/racebin:$PATH" STRIX_TEST_HARNESS=1 sh "${1:-$SRC/tools/sign-index.sh}" --key "$TK" --pub "$TP" "$T/lnk" 2>&1); RC=$?; }
# 1. a link planted at index.sig after the checks: rename replaces the link, the victim stays untouched
mkrace sign "ln -s $T/victim.txt \$RACE_DIR/index.sig"
race_run
t "race, link planted at index.sig during signing: the victim is untouched" same "$(cat "$T/victim.txt")" victim
t "race, link at index.sig: the published signature is a regular file" test -f "$T/lnk/index.sig" -a ! -L "$T/lnk/index.sig"
t "race, link at index.sig: the step still succeeds (0)" rc 0
# 2. a link planted at every temporary-looking name: the step never opens one for writing
mkrace sign "for n in index.sig.new .index.sig .index.sig.XXXXXX .index.sig.000000; do ln -s $T/victim.txt \$RACE_DIR/\$n; done"
race_run
t "race, links at temporary-looking names: the victim is untouched" same "$(cat "$T/victim.txt")" victim
t "race, links at temporary names: the step succeeds (0)" rc 0
# 3. a directory planted at index.sig after the checks: not reported as success, nothing published
mkrace sign "mkdir \$RACE_DIR/index.sig"
race_run
t "race, directory planted at index.sig: refused (1)" rc 1
t "race, directory at index.sig: no success message" hasnt "sign-index: signed"
t "race, directory at index.sig: says it is not a regular file" has "not a regular file"
# 4. the index swapped for another one while the signature was made: the signature is removed
mkrace verify "printf 'module x y z 1 %s other.tar\\n' $(printf 'b%.0s' $(seq 64)) > \$RACE_DIR/index"
race_run
t "race, index swapped while it was signed: refused (1)" rc 1
t "race, index swapped: the signature was removed" absent "$T/lnk/index.sig"
t "race, index swapped: says the index changed" has "the index changed while it was signed"
# mutation: without the checks after the rename, a directory planted at index.sig is reported as success, so the
# race test above can go red
sed -e '/is not a regular file after the rename/d' -e '/does not verify $DIR\/index after the rename/d' "$SRC/tools/sign-index.sh" > "$T/sign-index.mut.sh"
t "the mutation changed the script" sh -c '! cmp -s "$1" "$2"' x "$T/sign-index.mut.sh" "$SRC/tools/sign-index.sh"
mkrace sign "mkdir \$RACE_DIR/index.sig"
race_run "$T/sign-index.mut.sh"
t "mutated step (no check after the rename): a planted directory is reported as success, so the test can go red" has "sign-index: signed"
rm -rf "$T/lnk" "$T/victim.txt" "$T/sign-index.mut.sh" "$T/racebin"
# the pinned fingerprint: a swapped firmware/prebuilt.pub is refused unless --pub is given on purpose
mkdir -p "$T/sx/tools" "$T/sx/firmware"; cp "$SRC/tools/sign-index.sh" "$T/sx/tools/"; cp "$TP" "$T/sx/firmware/prebuilt.pub"
OUT=$(env STRIX_TEST_HARNESS=1 sh "$T/sx/tools/sign-index.sh" --key "$TK" "$PRE" 2>&1); RC=$?
t "a swapped public key in firmware/ is refused (1)" rc 1
t "swapped key: says it is not the pinned fingerprint" has "not the pinned"
t "the pinned fingerprint in the script is the documented one" grep -q "^PINNED_FPR=$FPR" "$SRC/tools/sign-index.sh"
rm -rf "$T/sx"
# consumer side: no openssl at all
mk_index; SI --key "$TK" --pub "$TP" "$PRE" >/dev/null 2>&1
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_OPENSSL=nosuch-openssl-xyz"; run install
chk_refusal "consumer without openssl" 4 "openssl is not installed"
t "consumer without openssl: never built instead" notinlog "make "
# a truncated signature is refused by the consumer
mk_index; SI --key "$TK" --pub "$TP" "$PRE" >/dev/null 2>&1
sz=$(wc -c < "$PRE/index.sig" | tr -d ' '); head -c $((sz / 2)) "$PRE/index.sig" > "$PRE/index.sig.cut"; mv "$PRE/index.sig.cut" "$PRE/index.sig"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$TP STRIX_PREBUILT_PUBKEY_OVERRIDE=1"; run install
chk_refusal "truncated signature" 4 "failed its signature check"
# the packaged key wins over an operator key unless the override is explicit
mk_index; SI --key "$TK" --pub "$TP" "$PRE" >/dev/null 2>&1
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$TP"; run install
chk_refusal "an operator key does not replace the packaged key" 4 "failed its signature check"
newroot; XENV="STRIX_PREBUILT_URL=file://$PRE STRIX_PREBUILT_PUBKEY=$TP STRIX_PREBUILT_PUBKEY_OVERRIDE=1"; run install
t "the explicit override uses the operator key (0)" rc 0
t "the override is said on the console" has "instead of the packaged key"
# missing openssl: a PATH with the base tools but no openssl
mkdir -p "$T/nossl"; for x in sh sed awk tr cat head wc stat dirname mktemp rm cp mv chown id grep tar sha256 uname mkdir date; do p=$(command -v $x 2>/dev/null) && [ -x "$p" ] && ln -sf "$p" "$T/nossl/$x"; done
OUT=$(env PATH="$T/nossl" STRIX_TEST_HARNESS=1 /bin/sh "$SRC/tools/sign-index.sh" --key "$TK" --pub "$TP" "$PRE" 2>&1); RC=$?
t "publish step without openssl is refused (1)" rc 1
t "no openssl: says so" has "openssl is not installed"
OUT=$(SI --help 2>&1); RC=$?
t "--help works (0)" rc 0
t "--help says what it does" has "sign DIR/index"
t "--help prints no script code" hasnt "here=\$("
t "--help prints no key path assignment" hasnt "KEY=\${"

echo "== 8. varying configurations: board decorators, dGPU, external display, instance binding"
# jq-free JSON field read of a flat string value
jf() { printf '%s\n' "$OUT" | sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p" | sed -n 1p; }
# 8a. the device is found by vendor and device ID plus the display class, whatever its bus position, subsystem,
# class subtype or the presence of another GPU; the board is only a label
newroot; XENV="STRIX_PCI_FILE=$FX/pci-laptop-dgpu.txt"; run --json check
t "dGPU listed first: the AMD device is still found (0)" rc 0
t "dGPU first: device id 150e" same "$(jf device)" 150e
t "dGPU first: subsystem read from the device" same "$(jf subsystem)" f111:000d
t "the Framework subsystem is a board decorator by label" same "$(jf board)" "Framework Computer (observed)"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-other-board.txt"; run --json check
t "another vendor's subsystem, no dGPU: supported (0)" rc 0
t "another subsystem: same device found" same "$(jf device)" 150e
t "an unknown board is the plain family base" same "$(jf board)" generic
newroot; XENV="STRIX_PCI_FILE=$FX/pci-no-subsystem.txt"; run --json check
t "no subsystem in the pciconf line, no dGPU: supported (0)" rc 0
t "no subsystem: generic board" same "$(jf board)" generic
newroot; XENV="STRIX_PCI_FILE=$FX/pci-laptop-dgpu.txt"; run install
t "install with a dGPU on the bus (0)" rc 0
XENV="STRIX_PCI_FILE=$FX/pci-laptop-dgpu.txt"; run load
t "load with a dGPU on the bus (0)" rc 0
t "load: the panel is lit" has "panel is lit"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run --json check
t "an NVIDIA-only machine is not a supported device (3)" rc 3
# no card or unit number is written into the tools
t "no card number or drm unit number is hardcoded in the tools" sh -c '! grep -rnE "card[0-9]|drmn?[0-9]" "$1/tools/providers" "$1/tools/lib" "$1/tools/strix-amdgpu" "$1/devd" "$1/rc.d" | grep -vE "^[^:]*:[0-9]+:[[:space:]]*#" | grep -q .' x "$SRC"
t "no panel resolution is hardcoded in the tools" sh -c '! grep -rnE "2560|1600|1920|1080" "$1/tools/providers" "$1/tools/lib" "$1/tools/strix-amdgpu" | grep -q .' x "$SRC"
# 8b. binding to the amdgpu instance: amdgpu is drmn1 here, drmn0 is another GPU
printf '[drm] amdgpu kernel modesetting enabled.\n[drm] Display Core v3.2.301 initialized on DCN 3.5\n[drm] Initialized amdgpu 3.57.0 20150101 for drmn1 on minor 1\nfb0: amdgpudrmfb frame buffer device\n' > "$T/dm.unit1"
printf 'sys.device.drmn0.card0-eDP-2.status: connected\nsys.device.drmn1.card1-eDP-1.status: disconnected\n' > "$T/sc.other-connected"
inst; XENV="FAKE_DMESG=$T/dm.unit1 FAKE_SYSCTL=$T/sc.other-connected"; run load
t "another GPU's connected connector does not light amdgpu's panel: dark (1)" rc 1
t "other GPU's connector: says no connector reports connected" has "no connector reports connected"
printf 'sys.device.drmn0.card0-eDP-2.status: connected\nsys.device.drmn1.card1-eDP-1.status: connected\n' > "$T/sc.both"
inst; XENV="FAKE_DMESG=$T/dm.unit1 FAKE_SYSCTL=$T/sc.both"; run load
t "amdgpu is drmn1 and its own connector is connected: lit (0)" rc 0
t "the evidence says which unit it was bound to" grep -q "bound-to drmn1" "$ROOT/$S/panel.evidence"
printf 'sys.device.card0-eDP-1.status: connected\n' > "$T/sc.nounit"
inst; XENV="FAKE_DMESG=$T/dm.unit1 FAKE_SYSCTL=$T/sc.nounit"; run load
t "a sysctl tree that names no unit falls back to every connector: lit (0)" rc 0
t "the fallback is recorded" grep -q "bound-to unit-unknown" "$ROOT/$S/panel.evidence"
# the backlight of another GPU does not stand in for amdgpu's
rm -rf "$T/bl2"; mkdir -p "$T/bl2"; : > "$T/bl2/nvidia_bl0"; : > "$T/bl2/amdgpu_bl0"
inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$SC_GOOD STRIX_BACKLIGHT_DIR=$T/bl2 FAKE_BRIGHTNESS_nvidia_bl0=0 FAKE_BRIGHTNESS_amdgpu_bl0=40"; run load
t "another GPU's backlight at 0 does not darken amdgpu's lit panel (0)" rc 0
inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$SC_GOOD STRIX_BACKLIGHT_DIR=$T/bl2 FAKE_BRIGHTNESS_nvidia_bl0=60 FAKE_BRIGHTNESS_amdgpu_bl0=0"; run load
t "another GPU's backlight on does not light amdgpu's dark one: dark (1)" rc 1
t "dark amdgpu backlight: says brightness 0" has "reads brightness 0"
mkdir "$T/foreign"; : > "$T/foreign/nvidia_bl0"
for brightness in 0 50; do
	inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$SC_GOOD STRIX_BACKLIGHT_DIR=$T/foreign FAKE_BRIGHTNESS=$brightness"; run load
	t "NVIDIA alone at $brightness gives no AMD evidence" has "no amdgpu backlight evidence"
	t "NVIDIA alone at $brightness leaves the guard unconfirmed" grep -q '^state=unconfirmed$' "$ROOT/$GF"
done
# 8c. an external display alone: no internal panel, so no backlight is required
printf 'sys.device.drmn0.card0-eDP-1.status: disconnected\nsys.device.drmn0.card0-DP-1.status: connected\n' > "$T/sc.external"
inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$T/sc.external STRIX_BACKLIGHT_DIR=$T/nobl"; run load
t "external display only, no backlight node: lit (0)" rc 0
t "external only: the connector is judged by its modeset, not a backlight" grep -q "connector card0-DP-1 connected driven\|connector DP-1 connected driven" "$ROOT/$S/panel.evidence"
printf 'sys.device.drmn0.card0-eDP-1.status: disconnected\nsys.device.drmn0.card0-DP-1.status: disconnected\n' > "$T/sc.nothing"
inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$T/sc.nothing STRIX_BACKLIGHT_DIR=$T/nobl"; run load
t "nothing connected at all is still dark (1)" rc 1
# an internal panel connected with no backlight is unconfirmed
inst; XENV="FAKE_DMESG=$DM_GOOD FAKE_SYSCTL=$SC_GOOD STRIX_BACKLIGHT_DIR=$T/nobl"; run load
t "internal panel connected but no backlight node: unknown (0)" rc 0
# 8d. firmware follows the discovered IP versions: every file set names files for the chip's own IP blocks
ipcheck() { awk -v M="$SRC/firmware/devices.manifest" '
	$1=="chip" { cur=$2; next }
	$1=="ip" && cur { for (i = 2; i <= NF; i++) { split($i, kv, "="); ip[cur, kv[1]] = kv[2] } }
	$1=="fwset" && cur { fw[cur] = $2 }
	$1=="file" || $1=="optional" { names[$2] = names[$2] " " $3 }
	END { bad = 0
		for (c in fw) for (k in ip) { split(k, kk, SUBSEP); if (kk[1] != c) continue
			blk = kk[2]; if (blk != "gc" && blk != "vcn" && blk != "sdma" && blk != "vpe" && blk != "psp" && blk != "dcn") continue
			v = ip[k]; n = split(v, p, "."); full = blk "_" p[1] "_" p[2] "_" p[3]; mm = blk "_" p[1] "_" p[2]
			found = 0; m = split(names[fw[c]], f, " ")
			for (j = 1; j <= m; j++) if (index(f[j], full) == 1 || index(f[j], mm "_") == 1) found = 1
			if (!found) { print c, blk, v, "has no file"; bad = 1 } }
		exit bad }' "$SRC/firmware/devices.manifest"; }
t "every chip lists firmware files for each of its own IP versions" ipcheck
t "the Strix ISP is IP 4.1.0 and no isp_4_1_1 file is pinned" sh -c 'grep -q "isp=4.1.0" "$1" && ! grep -q "isp_4_1_1" "$1"' x "$SRC/firmware/devices.manifest"

echo "== 9. the family table: sources, every family ID, an unknown ID, the runtime IP cross-check"
FT=$SRC/firmware/families.table
t "the table records pci.ids with its version" grep -q "^source pci.ids [0-9][0-9.]* sha256 [0-9a-f]\{64\}$" "$FT"
t "the table records the Mesa AMD tables with a full revision and licence" grep -q "^source mesa-amd-tables [0-9a-f]\{40\} files .* licence MIT$" "$FT"
t "the table records the linux-firmware revision and name count" grep -q "^source linux-firmware [0-9a-f]\{40\} names [0-9][0-9]* file " "$FT"
t "the firmware name list is names only and carries its revision" sh -c 'grep -q "^# linux-firmware-revision [0-9a-f]\{40\}$" "$1" && ! grep -v "^#" "$1" | grep -qv "^[a-z0-9_]*\.bin$"' x "$SRC/firmware/amdgpu-fwnames.txt"
t "the pinned firmware revision is the manifest's" sh -c '[ "$(sed -n "s/^source linux-firmware \([0-9a-f]*\) .*/\1/p" "$1")" = "$(sed -n "s/^revision //p" "$2" | sed -n 1p)" ]' x "$FT" "$SRC/firmware/devices.manifest"
t "no Linux or GPL driver table is named as a source" sh -c '! grep -qiE "linux.*(pci|amdgpu_drv|drivers/gpu)|gpl" "$1"' x "$FT"
GEN=$SRC/tools/gen-families.sh
if [ -r /usr/local/share/hwdata/pci.ids ] && [ -d "${STRIX_MESA_DIR:-/nonexistent}/src/amd/common" ]; then
	OUT=$(sh "$GEN" --out "$T/fam.regen" 2>&1); RC=$?
	t "the generator runs from the three sources (0)" rc 0
	t "the shipped table is what the generator writes from its sources" cmp -s "$T/fam.regen" "$FT"
	seed_case() {
		grep '^# mesa-revision ' "$SRC/firmware/families.seed" > "$T/seed.$1" &&
		    printf '%s\n' "$2" >> "$T/seed.$1"
	}
	seed_case badid 'id 1002:ffff chip nothing status recognized gc unknown basis inferred'
	OUT=$(sh "$GEN" --seed "$T/seed.badid" --out "$T/fam.bad" 2>&1); RC=$?
	t "a seed ID that pci.ids does not list fails the generator (1)" rc 1
	t "unknown seed ID: says it is not in pci.ids" has "is not in pci.ids"
	t "failed generator writes nothing" absent "$T/fam.bad"
	seed_case badgfx 'id 1002:150e chip strix1 status supported gc 11.5.1 basis mesa-device-table mesa CHIP_STRIX1'
	OUT=$(sh "$GEN" --seed "$T/seed.badgfx" --out "$T/fam.bad" 2>&1); RC=$?
	t "a GC version that the Mesa device table contradicts fails (1)" rc 1
	t "contradicting GC: says what Mesa names" has "Mesa device table has CHIP_STRIX1"
	seed_case badfw 'id 1002:164f chip phoenix status recognized gc 11.9.9 basis inferred'
	OUT=$(sh "$GEN" --seed "$T/seed.badfw" --out "$T/fam.bad" 2>&1); RC=$?
	t "a GC version with no firmware names fails (1)" rc 1
	t "no firmware names: says so" has "no gc_11_9_9_pfp.bin"
	seed_case badsym 'id 1002:150e chip strix1 status supported gc 11.5.0 basis mesa-device-table mesa CHIP_NOSUCH'
	OUT=$(sh "$GEN" --seed "$T/seed.badsym" --out "$T/fam.bad" 2>&1); RC=$?
	t "a chip symbol Mesa does not have fails (1)" rc 1
	t "unknown symbol: names the symbol" has "Mesa has no CHIP_NOSUCH"
	OUT=$(sh "$GEN" --pci-ids "$T/nosuch.ids" --out "$T/fam.bad" 2>&1); RC=$?
	t "a missing source is a usage-level refusal (2)" rc 2
fi
mkpci() { printf 'hostb0@pci0:0:0:0:\tclass=0x060000 rev=0x00 hdr=0x00 vendor=0x1022 device=0x1507 subvendor=0x1234 subdevice=0x5678\nnone0@pci0:9:0:0:\tclass=0x038000 rev=0x00 hdr=0x00 vendor=0x1002 device=0x%s subvendor=0x1234 subdevice=0x5678\n' "$1" > "$T/pci.$1"; }
for id in $(awk '$1=="id"{sub(/1002:/, "", $2); print $2}' "$FT"); do
	mkpci "$id"; line=$(grep "^id 1002:$id " "$FT"); st=$(printf '%s\n' "$line" | awk '{print $6}'); nm=$(printf '%s\n' "$line" | sed 's/.* name //'); chip=$(printf '%s\n' "$line" | awk '{print $4}')
	newroot; XENV="STRIX_PCI_FILE=$T/pci.$id"; run --json check
	t "family ID $id: check reports it as known" has '"family":{"known":true'
	t "family ID $id: check reports the chip $chip and status $st" has "\"chip\":\"$chip\",\"status\":\"$st\""
	newroot; XENV="STRIX_PCI_FILE=$T/pci.$id"; run install
	case $st in
	supported) t "family ID $id: a supported chip installs (0)" rc 0 ;;
	test)
		t "family ID $id: a test chip is refused without --test-device (3)" rc 3
		t "family ID $id: the refusal says it is a test device" has "a test device"
		newroot; XENV="STRIX_PCI_FILE=$T/pci.$id"; run --test-device install
		t "family ID $id: a test chip installs with --test-device (0)" rc 0 ;;
	recognized)
		t "family ID $id: a recognized chip is refused (3)" rc 3
		t "family ID $id: says it is recognized as its name" has "is recognized as $nm"
		t "family ID $id: says there is no pinned firmware set" has "no pinned firmware set"
		t "family ID $id: nothing was changed" absent "$ROOT/boot"
		t "family ID $id: gives a next step" has "next:" ;;
	esac
done
mkpci ffff; newroot; XENV="STRIX_PCI_FILE=$T/pci.ffff"; run install
t "an unknown 1002 ID is refused (3)" rc 3
t "unknown ID: says it is not a known AMD GPU ID" has "is not a known AMD GPU ID"
t "unknown ID: names the sources it was checked against" has "pci.ids "
t "unknown ID: nothing was changed" absent "$ROOT/boot"
t "unknown ID: gives a next step" has "next:"
newroot; XENV="STRIX_PCI_FILE=$T/pci.ffff"; run --json check
t "unknown ID: check says the family is not known" has '"family":{"known":false}'
# the runtime IP version is the family key: a display core of another DCN than the table's means unconfirmed
printf '[drm] amdgpu kernel modesetting enabled.\n[drm] Display Core v3.2.369 initialized on DCN 3.1\n[drm] Initialized amdgpu 3.57.0 20150101 for drmn0 on minor 0\nfb0: amdgpudrmfb frame buffer device\n' > "$T/dm.dcn31"
inst; XENV="FAKE_DMESG=$T/dm.dcn31"; run load
t "a display core of another DCN version than the table's is unconfirmed, not lit (0)" rc 0
t "DCN mismatch: says what the display core reports" has "reports DCN 3.1"
t "DCN mismatch: leaves the boot guard" test -f "$ROOT/$S/boot-guard"
t "DCN mismatch: evidence records both versions" grep -q "ip-check dcn observed 3.1 expected 3.5.0" "$ROOT/$S/panel.evidence"
inst; XENV=; run load
t "the matching DCN is recorded as such" grep -q "ip-check dcn observed 3.5 expected 3.5.0" "$ROOT/$S/panel.evidence"

echo "== 6. the stubs are gone"
t "the real providers do not say not implemented" sh -c "! grep -rq 'not implemented\|not written yet\|not available yet' $SRC/tools/providers $SRC/README.md $SRC/man"

echo "== 8. a second load or attach with amdgpu already loaded (a devd event takes the same path, tests/test-gpufw-hook.sh): the panel is judged by the whole buffer, and a guard needs positive evidence"
GUARD=boot-guard
# the driver loaded and the panel lit (the good buffer, which holds the once-only initialised lines): lit, and no guard
inst; XENV="FAKE_LOADED=amdgpu"; run load
t "loaded driver, lit panel: rc 0" rc 0
t "loaded driver, lit panel: says the panel is lit" has "panel is lit"
t "loaded driver, lit panel: no boot guard is written" absent "$ROOT/var/db/strix-amdgpu/$GUARD"
t "loaded driver, lit panel: nothing is loaded twice" notinlog "kldload"
inst; XENV="FAKE_LOADED=amdgpu"; run attach
t "attach with the driver loaded and the panel lit: rc 0" rc 0
t "attach with the driver loaded: no boot guard" absent "$ROOT/var/db/strix-amdgpu/$GUARD"
# the buffer has lost the once-only lines (it wrapped, or the machine ran long): nothing is known, so nothing is disabled
inst; XENV="FAKE_LOADED=amdgpu FAKE_DMESG=$T/dm.wrapped"; echo "nothing about the gpu here" > "$T/dm.wrapped"; run load
t "loaded driver, no evidence in the buffer: rc 0, it cannot tell" rc 0
t "loaded driver, no evidence: says it cannot tell" has "cannot tell"
t "loaded driver, no evidence: no boot guard is written" absent "$ROOT/var/db/strix-amdgpu/$GUARD"
# a failure the driver printed is positive evidence: the guard is written
inst; XENV="FAKE_LOADED=amdgpu FAKE_DMESG=$T/dm.lfail"; { cat "$DM_GOOD"; echo "drmn0: amdgpu_device_ip_init failed"; } > "$T/dm.lfail"; run load
t "loaded driver, a failure line: dark (1)" rc 1
t "loaded driver, a failure line: the guard says dark" grep -q "state=dark" "$ROOT/var/db/strix-amdgpu/$GUARD"
# a guard from an earlier boot is cleared by a lit panel on a second load
inst; printf 'state=unconfirmed\nreason=earlier\ntime=2026-12-23T00:00:00Z\n' > "$ROOT/var/db/strix-amdgpu/$GUARD"; XENV="FAKE_LOADED=amdgpu"; run load
t "loaded driver, lit panel clears an old guard" absent "$ROOT/var/db/strix-amdgpu/$GUARD"
# a variable in the caller's environment does not turn a first load into a reload: a buffer without the lines is dark
inst; XENV="PM_RELOAD=1 FAKE_DMESG=$T/dm.other2"; echo "nothing about the gpu here" > "$T/dm.other2"; run load
t "PM_RELOAD from the environment does not soften a first load (1)" rc 1
t "the first load still writes its guard" grep -q "state=dark" "$ROOT/var/db/strix-amdgpu/$GUARD"
# an external display that is lit, the driver loaded earlier and the buffer wrapped (no modeset line left): cannot tell, never dark
inst; XENV="$EXT FAKE_LOADED=amdgpu FAKE_DMESG=$T/dm.notdriven FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "loaded driver, HDMI display, modeset line gone from the buffer: rc 0" rc 0
t "loaded driver, HDMI display, modeset line gone: it cannot tell" has "cannot tell"
t "loaded driver, HDMI display, modeset line gone: no boot guard" absent "$ROOT/var/db/strix-amdgpu/$GUARD"
# the same buffer on a first load is a dark panel: the modeset line must be there after the load the check watched
inst; XENV="$EXT FAKE_DMESG=$T/dm.notdriven FAKE_SYSCTL=$PX/hdmi-connected.sysctl"; run load
t "first load, HDMI display, no modeset line: dark (1)" rc 1
# an older guard stays when the check cannot tell, and the message says so
inst; printf 'state=unconfirmed\nreason=earlier\ntime=2026-12-23T00:00:00Z\n' > "$ROOT/var/db/strix-amdgpu/$GUARD"; XENV="FAKE_LOADED=amdgpu FAKE_DMESG=$T/dm.other2"; run load
t "cannot tell with an older guard: rc 0" rc 0
t "cannot tell with an older guard: the older guard stays" grep -q "state=unconfirmed" "$ROOT/var/db/strix-amdgpu/$GUARD"
t "cannot tell with an older guard: the message names it" has "boot guard of an earlier boot stays"
inst; XENV="FAKE_LOADED=amdgpu FAKE_DMESG=$T/dm.other2"; run load
t "cannot tell without a guard: the message says the next boot is not affected" has "the next boot is not affected"

echo
echo "real providers: passed $PASS, failed $FAILN"
[ "$FAILN" = 0 ]
