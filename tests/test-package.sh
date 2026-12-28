#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# test-package.sh [BUILDDIR]: positive and negative tests, all on mocks. Scratch is
# BUILDDIR/tmp (never /tmp); nothing touches the real system. Not for root.
set -u
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
SRC=$(cd "$(dirname "$0")/.." && pwd)
BUILD=$(cd "${STRIX_BUILD:-${1:-$SRC/build}}" && pwd) || exit 2
[ "$(id -u)" != 0 ] || { echo "run the tests as a normal user, not root" >&2; exit 2; }
FX=$SRC/tests/fixtures
ARCH=$(sh "$SRC/tools/arch.sh") || exit 2
case $ARCH in amd64) OTHERARCH=arm64 ;; arm64) OTHERARCH=amd64 ;; *) echo "ARCH must be amd64 or arm64" >&2; exit 2 ;; esac
STAGE=${STRIX_TEST_STAGE:-$BUILD/stage/usr/local}
SERVER=${STRIX_TEST_SERVER:-$BUILD/server}
TOOL=$STAGE/sbin/strix-amdgpu
T=$BUILD/tmp/run.$$
mkdir -p "${T:?}/tmp"
trap 'chmod -R u+w "${T:?}" 2>/dev/null; rm -rf "${T:?}"' EXIT
export TMPDIR=$T/tmp
# kernel fixtures for the arch under test; the "other arch" one has no prebuilt module
KFX=$T/kfx; mkdir -p "$KFX"
for f in "$FX"/kernel-*.txt; do
	case ${f##*/} in kernel-otherarch.txt) _a=$OTHERARCH ;; *) _a=$ARCH ;; esac
	sed -e "s/^ARCH=.*/ARCH=$_a/" "$f" > "$KFX/${f##*/}"
done
PASS=0 FAILN=0 N=0
t() { # t DESCRIPTION COMMAND...: the command must succeed
	_d=$1; shift
	if "$@"; then PASS=$((PASS + 1)); else FAILN=$((FAILN + 1)); echo "FAIL: $_d"; echo "      rc=$RC out: $(printf '%s' "${OUT:-}" | head -c 600 | tr '\n' '|')"; fi
}
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
hasnt() { ! has "$1"; }
rc() { [ "$RC" = "$1" ]; }
exists() { [ -e "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
same() { [ "$1" = "$2" ]; }
nfiles() { find "$1" -type f ! -path "$1/boot/firmware/amdgpu/.gpufw.lock" ! -path '*/var/db/strix-amdgpu/*' | wc -l | tr -d ' '; }

VER=$(cat "$STAGE/share/strix-amdgpu/VERSION"); VMAJ=$(echo $VER | cut -d. -f1 | sed "s/^0*//"); VMIN=$(echo $VER | cut -d. -f2 | sed "s/^0*//"); VPAT=$(echo $VER | cut -d. -f3 | sed "s/^0*//")
PKGTAR=strix-amdgpu-$VER.tar
BASEENV="STRIX_PROVIDER_NET=fake STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_KMOD=mock STRIX_PROVIDER_KLD=dryrun STRIX_PROVIDER_PANEL=mock STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$KFX/kernel-match.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console STRIX_KLD_LOG=$T/kld.log"
XENV=
. "$SRC/tests/fixture-python.sh"
newroot() { N=$((N + 1)); ROOT=$T/r$N; target_python; initial=$(find "$ROOT" | sort); XENV=; : > "$T/console"; rm -f "${T:?}/kld.log"; }
run() { OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT "$TOOL" "$@" 2>&1); RC=$?; }
runi() { OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT sh "$SERVER/install.sh" "$@" 2>&1); RC=$?; }
snap() { (cd "$1" && find . ! -path './var' ! -path './var/db' ! -path './var/db/strix-amdgpu*' | sort; find . -type f ! -path './var/db/strix-amdgpu/*' | sort | while read f; do cat "$f"; done | cksum); }
manhash() { awk -v n="$1" '$3==n{print $5}' "$STAGE/share/strix-amdgpu/devices.manifest"; }
FW=boot/firmware/amdgpu
break_fw() { # break_fw KIND NAME: tamper with the copy in $T/srv
	_f=$T/srv/firmware/$2
	case $1 in
	flip) printf 'X' | dd of="$_f" bs=1 seek=3 conv=notrunc 2>/dev/null ;;
	trunc) head -c 100 "$_f" > "$_f.t"; mv "$_f.t" "$_f" ;;
	grow) { cat "$_f"; printf 'extra'; } > "$_f.t"; mv "$_f.t" "$_f" ;;
	huge) head -c 2000000 /dev/zero > "$_f" ;;
	empty) : > "$_f" ;;
	gone) rm -f "${_f:?}" ;;
	esac
}
# outside_snap ROOT: every file and directory under the test scratch area except the
# installation root and the package copy under test, with its size. The strict form of
# "nothing outside the root": any stray entry anywhere in the scratch area shows up.
outside_snap() { (cd "$T" && find . \( -path "./${1#$T/}" -o -path ./hs \) -prune -o -print | sort | while read _f; do echo "$_f $(wc -c < "$_f" 2>/dev/null)"; done); }
# a private copy of the server to tamper with
cp_server() { rm -rf "${T:?}/srv"; cp -R "$SERVER" "$T/srv"; }
cp_stage() { rm -rf "${T:?}/st"; cp -R "$BUILD/stage" "$T/st"; }

echo "== positive: hardware, kernel, version"
newroot; run check
t "check on the Strix fixture succeeds" rc 0
t "check names the device" has "1002:150e"
t "check sees a prebuilt module for this kernel" has "module prebuilt"
run --json check
t "check --json: supported true" has '"supported":true'
t "check --json: version integers" has "\"major\":$VMAJ,\"minor\":$VMIN,\"patch\":$VPAT"
run --json version
t "version --json string and integers" has "\"string\":\"$VER\",\"major\":$VMAJ,\"minor\":$VMIN,\"patch\":$VPAT"
newroot; run version
t "version prints the date version" has "$VER"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-otheramd.txt"; run check
t "an AMD ID the manifest does not list is refused even on the same cpu (3)" rc 3
newroot; XENV="STRIX_KERNEL_FILE=$KFX/kernel-cpu-intel.txt"; run check
t "the manifest id alone also passes the gate" rc 0

echo "== positive: install, status, load, rerun, uninstall"
newroot; run --dry-run install
t "dry-run install succeeds" rc 0
t "dry-run says it wrote nothing" has "nothing was written"
t "dry-run preserves the root" same "$(find "$ROOT" | sort)" "$initial"
newroot; run install
t "install succeeds" rc 0
t "install reports the prebuilt module" has "module (prebuilt)"
t "firmware file present" exists "$ROOT/$FW/gc_11_5_0_pfp.bin"
ALLGOOD=1
for n in $(awk '($1=="file"||$1=="optional") && $2=="strix"{print $3}' "$STAGE/share/strix-amdgpu/devices.manifest"); do
	[ "$(sha256 -q "$ROOT/$FW/$n")" = "$(manhash "$n")" ] || ALLGOOD=0
done
t "every installed firmware file matches the manifest hash" same $ALLGOOD 1
t "tool installed" exists "$ROOT/usr/local/sbin/strix-amdgpu"
t "devd rule installed" exists "$ROOT/usr/local/etc/devd/strix-amdgpu.conf"
t "rc script installed" exists "$ROOT/usr/local/etc/rc.d/strix_amdgpu"
t "man page installed" exists "$ROOT/usr/local/share/man/man8/strix-amdgpu.8"
t "rc.conf.d enables the script" grep -q 'strix_amdgpu_enable="YES"' "$ROOT/etc/rc.conf.d/strix_amdgpu"
t "mock module sits outside /boot/modules" exists "$ROOT/var/db/strix-amdgpu/mock-modules/amdgpu.ko"
t "no real module path touched" absent "$ROOT/boot/modules"
SNAP1=$(snap "$ROOT")
run --json status
printf '%s\n' "$OUT" > "$T/status.json"
t "status --json matches the schema" python3 -I "$SRC/tests/py/validate.py" "$STAGE/share/strix-amdgpu/schemas/status.schema.json" "$T/status.json"
t "status says installed and full" has '"installed":true,"mode":"full"'
t "status firmware verified" has '"verified":true'
run status
t "status text" has "firmware: verified"
run install
t "rerun is a no-op" has "already installed"
t "rerun succeeds" rc 0
t "rerun changes nothing" same "$SNAP1" "$(snap "$ROOT")"
run load
t "load succeeds" rc 0
t "load reports a lit panel" has "panel is lit"
t "load only dry-runs kldload" has "dry run: would kldload amdgpu"
XENV="STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_KLD=record"; run load
t "a plug-in kld provider is used" same "$(cat "$T/kld.log" 2>/dev/null)" loaded
XENV=; run uninstall
t "uninstall succeeds" rc 0
t "uninstall removes the firmware" absent "$ROOT/$FW/gc_11_5_0_pfp.bin"
t "uninstall removes the tool" absent "$ROOT/usr/local/sbin/strix-amdgpu"
t "uninstall removes the state" absent "$ROOT/var/db/strix-amdgpu"
t "uninstall leaves no payload files" same "$(nfiles "$ROOT")" 0
run uninstall
t "second uninstall is a no-op" has "nothing to uninstall"
t "second uninstall succeeds" rc 0

echo "== positive: other kernel builds from source, ident must match"
newroot; XENV="STRIX_KERNEL_FILE=$KFX/kernel-newk.txt"; run install
t "new kernel number: install succeeds" rc 0
t "new kernel number builds from source" has "module (built)"
t "the built module is stamped for that kernel" grep -q "K=1600031" "$ROOT/var/db/strix-amdgpu/mock-modules/amdgpu.ko"
newroot; XENV="STRIX_KERNEL_FILE=$KFX/kernel-ident.txt"; run install
t "same K, other ident: the prebuilt module is not used" has "module (built)"
t "the module is not the prebuilt one" grep -q "built-from=src" "$ROOT/var/db/strix-amdgpu/mock-modules/amdgpu.ko"

echo "== positive: offline firmware, load --fetch, devd hook"
newroot; run install
rm -rf "${T:?}/fwcopy"; mkdir "$T/fwcopy"; cp "$SERVER"/firmware/*.bin "$T/fwcopy/"
rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
XENV="STRIX_URL=file://$T/nowhere"; run --from-dir "$T/fwcopy" firmware
t "firmware --from-dir repairs with the source unreachable" rc 0
t "the file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV=; run load
t "load without --fetch refuses missing firmware" rc 4
t "no kldload happened on that refusal" hasnt "would kldload"
run load --fetch
t "load --fetch fetches then loads" rc 0
t "load --fetch restored the file" exists "$ROOT/$FW/gc_11_5_0_me.bin"
mkdir -p "$ROOT/var/run"; : > "$ROOT/var/run/strix_amdgpu.boot-done"   # the rc script of this boot has run
run hook vendor 0x1002 device 0x150e class 0x030000
t "devd hook on the AMD display device loads" has "panel is lit"
run hook vendor 0x10de device 0x2d04 class 0x030200
t "devd hook ignores another vendor" rc 0
t "and says so" has "ignoring"
XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run hook vendor 0x1002 device 0x150e class 0x030000
t "hook with no Strix device live ignores the event" has "ignoring"

echo "== positive: one-line installer"
newroot; runi --dry-run
t "installer --dry-run passes" rc 0
t "installer --dry-run writes nothing" same "$(find "$ROOT" | sort)" "$initial"
runi
t "installer installs" rc 0
t "installer put the firmware in place" exists "$ROOT/$FW/vcn_4_0_5.bin"
SNAP2=$(snap "$ROOT")
runi
t "installer rerun succeeds" rc 0
t "installer rerun is a no-op" has "already installed"
t "installer rerun changes nothing" same "$SNAP2" "$(snap "$ROOT")"
runi --uninstall
t "installer --uninstall succeeds" rc 0
t "installer --uninstall removes everything" same "$(nfiles "$ROOT")" 0
runi --uninstall
t "installer --uninstall is idempotent" rc 0
runi --help
t "installer --help" has "usage:"

echo "== negative: hardware, root, options"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run install
t "no AMD GPU: refused (3)" rc 3
t "one clear line" has "no Radeon 890M (Strix Point) found"
t "nothing written" same "$(nfiles "$ROOT")" 0
runi
t "installer: no AMD GPU refused with the same line" has "no AMD GPU found"
t "installer: exit 3" rc 3
newroot; XENV="STRIX_PCI_FILE=$FX/pci-otheramd.txt STRIX_KERNEL_FILE=$KFX/kernel-cpu-intel.txt"; run install
t "wrong PCI ID and wrong cpu: refused" rc 3
t "names the device" has "1002:1638"
run check
t "check exits 3 too" rc 3
newroot; XENV="STRIX_PCI_FILE=$T/does-not-exist"; run install
t "missing PCI fixture: usage error" rc 2
newroot; : > "$T/empty.txt"; XENV="STRIX_PCI_FILE=$T/empty.txt"; run install
t "empty PCI list: refused" rc 3
# non-root: no STRIX_ROOT, so the root rule applies; it refuses before any write
OUT=$(env $BASEENV STRIX_UID=1001 "$TOOL" install 2>&1); RC=$?
t "non-root install refused (3)" rc 3
t "non-root message says root" has "must run as root"
OUT=$(env $BASEENV STRIX_UID=1001 sh "$SERVER/install.sh" 2>&1); RC=$?
t "non-root installer refused (3)" rc 3
t "non-root installer says root" has "must run as root"
OUT=$(env $BASEENV STRIX_UID=1001 "$TOOL" --dry-run install 2>&1); RC=$?
t "dry run does not need root (it writes nothing)" rc 0
newroot; run bogus
t "unknown command: usage (2)" rc 2
run
t "no command: usage (2)" rc 2
run --nope status
t "unknown option: usage (2)" rc 2
newroot; XENV="STRIX_URL=http://example.invalid/x"; run install
t "http:// source refused" rc 2
XENV="STRIX_PROVIDER_FETCH=../../etc/passwd"; run install
t "hostile provider name refused" rc 2
XENV="STRIX_PROVIDER_FETCH=nosuch"; run install
t "unknown provider refused" rc 2
OUT=$(env $BASEENV STRIX_ROOT="$T/a b" "$TOOL" install 2>&1); RC=$?
t "root path with a space refused" rc 2

echo "== two chips: Strix (product) and Navi 33 (test target)"
newroot; run --json check
t "Strix: chip, target and expected IP blocks reported" has '"chip":"strix","target":"product","ip":{"gc":"11.5.0"'
t "Strix: its own firmware set" has '"firmware_set":"strix"'
newroot; XENV="STRIX_PCI_FILE=$FX/pci-navi33.txt STRIX_KERNEL_FILE=$KFX/kernel-otherarch.txt"; run install
t "Navi 33 without --test-device: refused (3)" rc 3
t "refusal says it is a test device, not the product" has "a test device, not the product target"
t "refusal names the flag" has "--test-device"
t "nothing written for the refused Navi 33" same "$(nfiles "$ROOT")" 0
run check
t "check on Navi 33 without the flag: exit 3" rc 3
run --json check
t "check --json reports not accepted" has '"accepted":false'
t "check --json: chip navi33 target test" has '"chip":"navi33","target":"test"'
t "check --json: Navi 33 expected IP blocks" has '"gc":"11.0.2","dcn":"3.2.1"'
runi
t "installer: Navi 33 without the flag refused (3)" rc 3
run --test-device check
t "check --test-device on Navi 33 succeeds" rc 0
run --test-device --dry-run install
t "dry run with --test-device passes" rc 0
t "dry run says plainly it is a test target" has "test target, not the product target"
run --test-device install
t "install --test-device on Navi 33 (other-arch kernel) succeeds" rc 0
t "plain statement: not the product target" has "NOTE: Radeon RX 7600 (Navi 33) is a test target, not the product target"
t "built from source for the other arch" has "module (built)"
t "Navi 33 firmware installed" exists "$ROOT/$FW/gc_11_0_2_pfp.bin"
t "Navi 33 firmware matches the manifest" same "$(sha256 -q "$ROOT/$FW/dcn_3_2_1_dmcub.bin")" "$(manhash dcn_3_2_1_dmcub.bin)"
t "no Strix firmware installed for Navi 33" absent "$ROOT/$FW/gc_11_5_0_pfp.bin"
SNAPN=$(snap "$ROOT")
run --json status
printf '%s\n' "$OUT" > "$T/status-n33.json"
t "status for Navi 33 matches the schema" python3 -I "$SRC/tests/py/validate.py" "$STAGE/share/strix-amdgpu/schemas/status.schema.json" "$T/status-n33.json"
t "status reports the chip and its IP blocks" has '"chip":"navi33","target":"test","ip":{"gc":"11.0.2"'
t "status verified firmware for the right set" has '"verified":true'
run --test-device install
t "Navi 33 rerun is a no-op" has "already installed"
t "Navi 33 rerun changes nothing" same "$SNAPN" "$(snap "$ROOT")"
run load
t "load on Navi 33 needs no flag once installed" rc 0
t "load on Navi 33 reports a lit panel" has "panel is lit"
mkdir -p "$ROOT/var/run"; : > "$ROOT/var/run/strix_amdgpu.boot-done"
run hook vendor 0x1002 device 0x7480 class 0x030000
t "devd hook for Navi 33 loads" has "panel is lit"
printf 'X' | dd of="$ROOT/$FW/vcn_4_0_4.bin" bs=1 seek=2 conv=notrunc 2>/dev/null
run load
t "Navi 33 firmware changed on disk: load refused (4)" rc 4
run load --fetch
t "load --fetch repairs the Navi 33 set" rc 0
XENV="STRIX_PCI_FILE=$FX/pci-strix.txt"; run load
t "the GPU changed to a different chip: load refused (3)" rc 3
XENV=; run uninstall
t "Navi 33 uninstall succeeds" rc 0
t "Navi 33 uninstall leaves no files" same "$(nfiles "$ROOT")" 0
newroot; XENV="STRIX_PCI_FILE=$FX/pci-navi33.txt STRIX_KERNEL_FILE=$KFX/kernel-otherarch.txt"; runi --test-device
t "installer --test-device on Navi 33 succeeds" rc 0
runi --uninstall
t "installer --uninstall after it" rc 0
newroot; cp_server; break_fw flip gc_11_0_2_rlc.bin; BEFORE=$(snap "$ROOT")
XENV="STRIX_PCI_FILE=$FX/pci-navi33.txt STRIX_KERNEL_FILE=$KFX/kernel-otherarch.txt STRIX_URL=file://$T/srv"; run --test-device install
t "Navi 33 bad firmware hash: refused (4)" rc 4
t "Navi 33 bad hash: rolled back" same "$BEFORE" "$(snap "$ROOT")"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-navi44.txt"; runi --dry-run
t "installer: Navi 44 without the flag refused (3)" rc 3
t "installer: Navi 44 refusal identifies the test device" has "Radeon RX 9060 XT (Navi 44) (1002:7590): a test device"
t "installer: Navi 44 refusal names the flag" has "--test-device"
runi --dry-run --test-device
t "installer: Navi 44 dry run with the flag succeeds" rc 0
t "installer: Navi 44 dry run identifies the test target" has "test target"
t "installer: Navi 44 dry run leaves no files" same "$(nfiles "$ROOT")" 0
run --json --test-device check
t "Navi 44 check picks its own firmware set" has '"firmware_set":"navi44"'

echo "== first-light loader profile for every package target"
PACKAGE_SHARE=$STAGE/share/strix-amdgpu
LOADER_PROFILE=boot/loader.conf.d/strix-amdgpu.conf
DC_MASK=compat.linuxkpi.amdgpu_dcdebugmask
for chip in $(awk '$1 == "chip" {print $2}' "$PACKAGE_SHARE/devices.manifest"); do
	case $chip in
	strix|navi44) mask=0xc10 ;;
	navi33) mask=0x410 ;;
	*) t "$chip has a tested first-light mask" false; continue ;;
	esac
	t "$chip has a first-light row in the package" awk -v chip="$chip" '
		$1 == "first" && $2 == chip { found = 1 }
		END { exit !found }
	' "$PACKAGE_SHARE/tunables.table"
	newroot; XENV="STRIX_PCI_FILE=$FX/pci-$chip.txt"
	run --test-device --dry-run install
	device_name=$(awk -v chip="$chip" '
		$1 == "chip" { selected = ($2 == chip) }
		selected && $1 == "name" { sub(/^[[:space:]]*name[[:space:]]+/, ""); print; exit }
	' "$PACKAGE_SHARE/devices.manifest")
	t "$chip dry-run install names the selected device" has "dry run: device $device_name"
	run --test-device install
	t "$chip installs with first-light defaults" rc 0
	t "$chip loader profile contains the expected mask" grep -Fxq "$DC_MASK=\"$mask\"" "$ROOT/$LOADER_PROFILE"
	run tunables
	t "$chip tunables succeeds" rc 0
	t "$chip tunables reports the expected mask" has "$DC_MASK = $mask"

	cp_stage
	awk -v chip="$chip" '$1 != "first" || $2 != chip' "$PACKAGE_SHARE/tunables.table" > "$T/st/usr/local/share/strix-amdgpu/tunables.table"
	TOOL=$T/st/usr/local/sbin/strix-amdgpu
	newroot; XENV="STRIX_PCI_FILE=$FX/pci-$chip.txt"
	run --test-device install
	t "$chip install refuses a missing first-light row" rc 1
	t "$chip install explains the missing first-light row" has "chip $chip has no row for first-light values"
	t "$chip refused install leaves no loader profile" absent "$ROOT/$LOADER_PROFILE"
	t "$chip refused install leaves no payload files" same "$(nfiles "$ROOT")" 0
	other_chip=strix
	[ "$chip" != strix ] || other_chip=navi33
	XENV="STRIX_PCI_FILE=$FX/pci-$other_chip.txt"
	run tunables
	t "$chip tunables refuses a missing first-light row" rc 3
	t "$chip tunables explains the missing first-light row" has "chip $chip has no row for first-light values"
	TOOL=$STAGE/sbin/strix-amdgpu
done

newroot; XENV="STRIX_PCI_FILE=$FX/pci-intel.txt"; run --test-device install
t "an Intel GPU is refused even with --test-device (3)" rc 3
newroot; XENV="STRIX_PCI_FILE=$FX/pci-otheramd.txt STRIX_KERNEL_FILE=$KFX/kernel-cpu-intel.txt"; run --test-device install
t "an unlisted AMD GPU is refused even with --test-device (3)" rc 3
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run --test-device install
t "no AMD GPU is refused even with --test-device (3)" rc 3
newroot; XENV="STRIX_PCI_FILE=$FX/pci-strix.txt"; run --test-device install
t "--test-device on the Strix laptop is harmless and says nothing of a test target" hasnt "test target"
t "Strix with --test-device installs the Strix set" exists "$ROOT/$FW/gc_11_5_0_pfp.bin"

echo "== negative: kernel"
newroot; cp_stage
grep -v '^src ' "$T/st/usr/local/share/strix-amdgpu/kmods.index" > "$T/ix"; cp "$T/ix" "$T/st/usr/local/share/strix-amdgpu/kmods.index"
OUT=$(env $BASEENV STRIX_KERNEL_FILE=$KFX/kernel-ident.txt STRIX_ROOT=$ROOT "$T/st/usr/local/sbin/strix-amdgpu" install 2>&1); RC=$?
t "wrong ident and no source offered: refused" rc 3
t "message names the kernel" has "1600030"
t "nothing written" same "$(nfiles "$ROOT")" 0
newroot; run install
XENV="STRIX_KERNEL_FILE=$KFX/kernel-newk.txt"; run load
t "kernel changed after install: load refused (3)" rc 3
t "refusal tells the operator on the console" grep -q "kernel changed" "$T/console"
t "console message says what the panel does" grep -q "panel stays" "$T/console"
t "the driver was not loaded" hasnt "would kldload"
run status
t "status shows the module no longer matches" has "module matches: no"
run install
t "reinstall for the new kernel succeeds" rc 0
t "reinstall rebuilt it" has "module (built)"

echo "== negative: firmware and downloads"
for kind in flip trunc grow huge empty; do
	newroot; cp_server; break_fw $kind gc_11_5_0_rlc.bin; BEFORE=$(snap "$ROOT")
	XENV="STRIX_URL=file://$T/srv"; run install
	case $kind in flip) word="sha256" ;; trunc|empty) word="truncated" ;; grow) word="oversized" ;; huge) word="larger" ;; esac
	t "firmware $kind: refused (4)" rc 4
	t "firmware $kind: message says $word" has "$word"
	t "firmware $kind: names the file" has "gc_11_5_0_rlc.bin"
	t "firmware $kind: rolled back, nothing left" same "$BEFORE" "$(snap "$ROOT")"
	t "firmware $kind: no firmware dir left" absent "$ROOT/$FW"
done
newroot; cp_server; break_fw gone gc_11_5_0_rlc.bin; XENV="STRIX_URL=file://$T/srv"; run install
t "required firmware missing at the source: refused (5)" rc 5
newroot; cp_server; break_fw gone umsch_mm_4_0_0.bin; XENV="STRIX_URL=file://$T/srv"; run install
t "optional firmware missing at the source: still installs" rc 0
t "the optional file is simply absent" absent "$ROOT/$FW/umsch_mm_4_0_0.bin"
newroot; cp_server; break_fw flip umsch_mm_4_0_0.bin; XENV="STRIX_URL=file://$T/srv"; run install
t "optional firmware with a bad source hash fails installation" rc 4
t "optional firmware that fails its hash is not installed" absent "$ROOT/$FW/umsch_mm_4_0_0.bin"
# modules and sources
newroot; cp_server; printf 'X' | dd of="$T/srv/kmods/$ARCH-1600030-GENERIC/amdgpu.ko" bs=1 seek=2 conv=notrunc 2>/dev/null
XENV="STRIX_URL=file://$T/srv"; run install
t "prebuilt module with a bad hash: refused (4)" rc 4
t "nothing left behind" same "$(nfiles "$ROOT")" 0
newroot; cp_server; head -c 10 "$T/srv/src/src.txz" > "$T/x"; cp "$T/x" "$T/srv/src/src.txz"
XENV="STRIX_URL=file://$T/srv STRIX_KERNEL_FILE=$KFX/kernel-newk.txt"; run install
t "truncated source archive: refused (4)" rc 4
newroot; XENV="STRIX_URL=file://$T/nothing-here"; run install
t "no server: refused as network failure (5)" rc 5
t "the remedy works without a network" has "--url file:///path/to/release"
t "no network: nothing written" same "$(nfiles "$ROOT")" 0
newroot; XENV="STRIX_URL=https://127.0.0.1:1/x STRIX_FETCH_TIMEOUT=3"; run install
t "connection refused: network failure (5)" rc 5
XENV="STRIX_URL=file://$T/nothing-here"; runi
t "installer with no network: exit 5" rc 5
t "installer with no network: offline remedy" has "STRIX_URL=file:///path/to/release"
newroot; run install
XENV="STRIX_URL=file://$T/nothing-here"; run --dry-run install
t "installed and healthy needs no network" has "already installed"
# the package itself
for kind in dotdot absolute symlink hardlink newline space fifo; do
	newroot; rm -rf "${T:?}/hs"; mkdir "$T/hs"; cp "$SERVER"/install.sh "$T/hs/"
	python3 -I "$SRC/tests/py/mkhostile.py" $kind "$T/hs/$PKGTAR"
	sz=$(wc -c < "$T/hs/$PKGTAR" | tr -d ' '); h=$(sha256 -q "$T/hs/$PKGTAR")
	sed -e "s/^PKG_SIZE=.*/PKG_SIZE=$sz/" -e "s/^PKG_SHA256=.*/PKG_SHA256=$h/" "$T/hs/install.sh" > "$T/hs/i2.sh"
	OUTSIDE_BEFORE=$(outside_snap "$ROOT")
	OUT=$(env $BASEENV STRIX_URL=file://$T/hs STRIX_ROOT=$ROOT sh "$T/hs/i2.sh" 2>&1); RC=$?
	t "hostile package ($kind): refused (4)" rc 4
	t "hostile package ($kind): nothing executed" hasnt PWNED
	t "hostile package ($kind): nothing written" same "$(nfiles "$ROOT")" 0
	t "hostile package ($kind): nothing outside the root" same "$OUTSIDE_BEFORE" "$(outside_snap "$ROOT")"
	t "hostile package ($kind): the scratch directory exists and is empty of work directories" test -d "$T/tmp"
	t "hostile package ($kind): no work directory left" same "$(ls -A "$T/tmp" | wc -l | tr -d ' ')" 0
	t "hostile package ($kind): no absolute-path file" absent /var/evil-abs
done
newroot; rm -rf "${T:?}/hs"; mkdir "$T/hs"; cp "$SERVER"/install.sh "$SERVER"/$PKGTAR "$T/hs/"
head -c 5000 "$T/hs/$PKGTAR" > "$T/hs/t"; mv "$T/hs/t" "$T/hs/$PKGTAR"
XENV="STRIX_URL=file://$T/hs"; runi
t "truncated package: refused (4)" rc 4
t "truncated package says so" has "wrong size"
{ cat "$SERVER/$PKGTAR"; head -c 3000000 /dev/zero; } > "$T/hs/$PKGTAR"; runi
t "oversized package: refused (4)" rc 4
cp "$SERVER/$PKGTAR" "$T/hs/"; printf 'X' | dd of="$T/hs/$PKGTAR" bs=1 seek=700 conv=notrunc 2>/dev/null; runi
t "flipped byte in the package: refused (4)" rc 4
t "flipped byte: sha256 named" has "sha256"

echo "== negative: manifest, state, paths"
newroot; cp_stage; echo "file ../../pwn.bin 10 $(printf 'a%.0s' $(seq 64))" >> "$T/st/usr/local/share/strix-amdgpu/devices.manifest"
OUT=$(env $BASEENV STRIX_ROOT=$ROOT "$T/st/usr/local/sbin/strix-amdgpu" install 2>&1); RC=$?
t "manifest with ../ name: refused" rc 1
t "malformed manifest named" has "malformed"
t "nothing written outside the root" absent "$T/pwn.bin"
newroot; run install; mkdir -p "$T/outside"; echo precious > "$T/outside/keep"
echo "$T/outside/keep" >> "$ROOT/var/db/strix-amdgpu/files"
run uninstall
t "hostile state file path: uninstall refused" rc 1
t "the outside file is untouched" exists "$T/outside/keep"
echo "$ROOT/usr/local/../../../x" > "$ROOT/var/db/strix-amdgpu/files"; run uninstall
t "state path with .. refused" rc 1
newroot; mkdir -p "$ROOT/boot/firmware" "$T/elsewhere"; ln -s "$T/elsewhere" "$ROOT/$FW"
run install
t "symlinked firmware dir: refused (1)" rc 1
t "symlink named in the message" has "symbolic link"
t "nothing written through the symlink" same "$(nfiles "$T/elsewhere")" 0
newroot; run install; rm "${ROOT:?}/$FW/vcn_4_0_5.bin"; ln -s "$T/outside/keep" "$ROOT/$FW/vcn_4_0_5.bin"
run load
t "firmware replaced by a symlink: load refused (4)" rc 4
t "and not loaded" hasnt "would kldload"
run status
t "status lists it as bad" has "vcn_4_0_5.bin"
rm "${ROOT:?}/$FW/vcn_4_0_5.bin"; cp "$SERVER/firmware/vcn_4_0_5.bin" "$ROOT/$FW/"
printf 'X' | dd of="$ROOT/$FW/sdma_6_1_0.bin" bs=1 seek=2 conv=notrunc 2>/dev/null
run load
t "firmware changed on disk: load refused (4)" rc 4
t "the console tells the operator" grep -q "stays on the firmware framebuffer or dark" "$T/console"
t "the console names the remedy" grep -q "strix-amdgpu firmware" "$T/console"
head -c 50 "$SERVER/firmware/sdma_6_1_0.bin" > "$ROOT/$FW/sdma_6_1_0.bin"; run load
t "truncated firmware on disk: load refused (4)" rc 4
run uninstall
t "uninstall succeeds with a modified firmware file" rc 0
t "the modified file is left in place" exists "$ROOT/$FW/sdma_6_1_0.bin"
t "and named" has "left"
newroot; run install; XENV="STRIX_MOCK_PANEL=dark"; : > "$T/console"; run load
t "panel stays dark after load: error (1)" rc 1
t "dark panel: the console says so" grep -q "panel did not light" "$T/console"
t "dark panel: the way back is named" grep -q "strix-amdgpu uninstall" "$T/console"
XENV=; run hook vendor ';rm' device 0x1 class 0x3
t "hostile hook arguments: usage (2)" rc 2
run hook vendor 0x1002 device 0x150e class '$(touch pwn)'
t "hostile hook arguments (substitution): usage (2)" rc 2
newroot; run load
t "load before install: refused (3)" rc 3
t "load before install tells the operator" grep -q "not set up" "$T/console"

echo "== negative: lock and rollback"
newroot; XENV="STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_FETCH=slow STRIX_SLOW_SECS=1"
( env $BASEENV $XENV STRIX_ROOT=$ROOT "$TOOL" install > "$T/first.out" 2>&1; echo $? > "$T/first.rc" ) &
FIRST=$!
sleep 1
run install
t "concurrent run refused (6)" rc 6
t "concurrent run names the lock" has "holds the lock"
wait $FIRST
t "the first run finished fine" same "$(cat "$T/first.rc")" 0
t "the first run installed" exists "$ROOT/$FW/vcn_4_0_5.bin"
newroot; mkdir -p "$ROOT/var/db/strix-amdgpu/lock"; sleep 60 & LP=$!; echo $LP > "$ROOT/var/db/strix-amdgpu/lock/pid"
run install
t "lock held by a live process: refused (6)" rc 6
kill $LP 2>/dev/null; wait $LP 2>/dev/null
run install
t "after the holder is gone the stale lock is recovered" rc 0
t "no lock left behind" absent "$ROOT/var/db/strix-amdgpu/lock"
lockrec() { # lockrec ROOT PID [START]: write a lock owner record (pid, then process start time)
	mkdir -p "$1/var/db/strix-amdgpu/lock"
	printf '%s\n%s\n' "$2" "${3:-$(LC_ALL=C TZ=UTC ps -o lstart= -p "$2" | sed 's/^ *//')}" > "$1/var/db/strix-amdgpu/lock/pid"
}
newroot; sleep 60 & LP=$!; lockrec "$ROOT" $LP
run install
t "lock held by a live process with the matching start time: refused (6)" rc 6
t "the live holder's lock is untouched" same "$(sed -n 1p "$ROOT/var/db/strix-amdgpu/lock/pid")" "$LP"
newroot; lockrec "$ROOT" $LP "Mon Jan  1 00:00:00 2001"
run install
t "pid reused by another process (start time differs): stale lock recovered" rc 0
t "pid reuse: no lock left behind" absent "$ROOT/var/db/strix-amdgpu/lock"
# the race: a taker has decided the lock is stale; before it acts, another run recovers
# it and takes it for a live holder. The slow taker must not steal that live lock.
newroot; sleep 60 & SLP=$!; sleep 0 & DEADP=$!; wait $DEADP; lockrec "$ROOT" $DEADP
cat > "$T/thief.sh" <<EOT
[ -e "$T/thief.done" ] && exit 0
: > "$T/thief.done"
rm -rf "$ROOT/var/db/strix-amdgpu/lock"
mkdir "$ROOT/var/db/strix-amdgpu/lock"
printf '%s\n%s\n' $SLP "\$(LC_ALL=C TZ=UTC ps -o lstart= -p $SLP | sed 's/^ *//')" > "$ROOT/var/db/strix-amdgpu/lock/pid"
EOT
rm -f "$T/thief.done"; XENV="STRIX_MOCK_LOCK_RACE=$T/thief.sh"; run install
t "race: the stale-lock taker does not steal a lock a live holder just took (6)" rc 6
t "race: the live holder's lock is still there" same "$(sed -n 1p "$ROOT/var/db/strix-amdgpu/lock/pid" 2>/dev/null)" "$SLP"
t "race: nothing was installed under the stolen lock" same "$(nfiles "$ROOT")" 0
kill $SLP $LP 2>/dev/null; wait $SLP $LP 2>/dev/null
# several takers on one stale lock: each either runs or is told the lock is held (6)
newroot; sleep 0 & DEADP=$!; wait $DEADP; lockrec "$ROOT" $DEADP
for i in 1 2 3 4 5 6; do ( env $BASEENV STRIX_ROOT=$ROOT "$TOOL" --dry-run firmware >/dev/null 2>&1; echo $? > "$T/par.$i" ) & done; wait
t "positive: six runs on one stale lock: none fails with an error, at least one proceeds" same "$(cat "$T"/par.[1-6] | grep -vc '^[06]$')$(cat "$T"/par.[1-6] | grep -c '^0$' | grep -vc '^0$')" 01
t "six runs on one stale lock: no lock or takeover mutex left behind" absent "$ROOT/var/db/strix-amdgpu/lock.take"
rm -f "$T"/par.[1-6]
newroot; run install; run uninstall
t "state removed after uninstall" absent "$ROOT/var/db/strix-amdgpu"
# partial install rolls back: each directory is made unwritable in turn
for d in usr/local/etc/devd etc/rc.conf.d usr/local/share/strix-amdgpu; do
	newroot; mkdir -p "$ROOT/$d"; touch "$ROOT/$d/.keep"; chmod 555 "$ROOT/$d"; BEFORE=$(snap "$ROOT")
	run install
	t "unwritable $d: install fails (1)" rc 1
	t "unwritable $d: says it undid everything" has "every change was undone"
	t "unwritable $d: tree is exactly as before" same "$BEFORE" "$(snap "$ROOT")"
	t "unwritable $d: no firmware left" absent "$ROOT/$FW"
	t "unwritable $d: no state left" absent "$ROOT/var/db/strix-amdgpu/state"
	t "unwritable $d: last error recorded for status" exists "$ROOT/var/db/strix-amdgpu/last_error"
	chmod 755 "$ROOT/$d"
	run install
	t "after fixing $d the install works" rc 0
done
# an upgrade that fails restores the previous install
newroot; run install; BEFORE=$(snap "$ROOT"); chmod 555 "$ROOT/etc/rc.conf.d"
XENV="STRIX_KERNEL_FILE=$KFX/kernel-newk.txt"; run install
t "failed upgrade: install fails (1)" rc 1
t "failed upgrade: previous install restored byte for byte" same "$BEFORE" "$(snap "$ROOT")"
chmod 755 "$ROOT/etc/rc.conf.d"

echo "== review fixes: gate order, records, state, docs"
newroot; XENV="STRIX_PCI_FILE=$FX/pci-both.txt"; run --json check
t "a listed ID wins over an earlier AMD device on the same cpu" has '"device":"150e"'
newroot; run install; run install --files-only
run --json status
t "files-only keeps a full install's state" has '"mode":"full"'
newroot; run install; rm "${ROOT:?}/etc/rc.conf.d/strix_amdgpu"; run install
t "boot enable file missing: rerun repairs it, not 'already installed'" exists "$ROOT/etc/rc.conf.d/strix_amdgpu"
t "and does not claim nothing to do" hasnt "already installed"
newroot; cp_server; break_fw gone umsch_mm_4_0_0.bin; XENV="STRIX_URL=file://$T/srv"; run install
cp "$SERVER/firmware/umsch_mm_4_0_0.bin" "$T/srv/firmware/"; run firmware
t "optional file appears later: firmware fetches it" exists "$ROOT/$FW/umsch_mm_4_0_0.bin"
run uninstall
t "firmware fetched after install is removed by uninstall" same "$(nfiles "$ROOT")" 0
newroot; run install; echo "$T/outside" >> "$ROOT/var/db/strix-amdgpu/dirs"; run uninstall
t "hostile directory in the state: uninstall refused" rc 1
t "the outside directory is untouched" exists "$T/outside/keep"
printf 'junk\n' > "$T/optjunk"; newroot; mkdir -p "$ROOT/$FW"; cp "$T/optjunk" "$ROOT/$FW/umsch_mm_4_0_0.bin"; cp_server; break_fw gone umsch_mm_4_0_0.bin
XENV="STRIX_URL=file://$T/srv"; run install
OPTH=$(manhash umsch_mm_4_0_0.bin)
t "a present optional file with a wrong hash and no good copy at the source: install refused (4)" rc 4
t "that refusal names the file" has "umsch_mm_4_0_0.bin"
t "that refusal gives the expected sha256" has "$OPTH"
t "that refusal wrote nothing but the file that was there" same "$(nfiles "$ROOT")" 1
newroot; run install
t "positive: a present optional file with the right hash loads" rc 0
run load
t "positive: load with every firmware file right" rc 0
printf 'X' | dd of="$ROOT/$FW/umsch_mm_4_0_0.bin" bs=1 seek=3 conv=notrunc 2>/dev/null; run load
t "a present optional file with a wrong hash (same size) is refused at load (4)" rc 4
t "load names the optional file" has "umsch_mm_4_0_0.bin"
t "load names it once in a message" same "$(printf '%s\n' "$OUT" | sed -n 1p | grep -o 'umsch_mm_4_0_0.bin' | wc -l | tr -d ' ')" 1
t "load names the firmware directory before the detail" has "firmware in $ROOT/$FW is missing or changed: umsch_mm_4_0_0.bin has the wrong sha256"
t "load gives the expected sha256" has "$OPTH"
t "load did not load the driver" hasnt "would kldload"
run --json status
t "status does not call the firmware verified" has '"verified":false'
cp "$T/optjunk" "$ROOT/$FW/umsch_mm_4_0_0.bin"; run load
t "a present optional file of the wrong size is refused at load too (4)" rc 4
t "that names the file and the expected sha256" has "$OPTH"
run firmware
t "firmware repairs the bad optional file" rc 0
run load
t "after the repair load succeeds" rc 0
newroot; cp_server; break_fw gone umsch_mm_4_0_0.bin; XENV="STRIX_URL=file://$T/srv"; run install; run load
t "positive: an absent optional file still loads" rc 0
OUT=$(env $BASEENV STRIX_UID=1001 STRIX_ROOT=$ROOT "$TOOL" --dry-run firmware 2>&1); RC=$?
t "firmware --dry-run needs no root" rc 0
newroot; XENV="STRIX_FWDIR=$T/elsewhere-fw"; run install
t "STRIX_FWDIR outside STRIX_ROOT refused (2)" rc 2
newroot; XENV="STRIX_FWDIR=$ROOT/../outside-fw/amdgpu"; run install
t "STRIX_FWDIR climbing out of STRIX_ROOT with .. refused (2)" rc 2
t "nothing was created outside STRIX_ROOT" absent "$ROOT/../outside-fw"
newroot; mkdir -p "$ROOT/var/db/strix-amdgpu/lock"; run install
t "lock with no pid is recovered after a short grace" rc 0
man_vars=$(grep -o 'STRIX_[A-Z_]*' "$SRC"/tools/strix-amdgpu "$SRC"/tools/lib/lib.sh "$SRC"/tools/providers/*.sh "$SRC"/install.sh | sed 's/.*://' | sort -u | grep -v 'STRIX_PROVIDER_\|STRIX_MOCK\|STRIX_SLOW\|STRIX_KLD_LOG\|STRIX_TEST_NOCHECK')
MISSING=; for v in $man_vars; do grep -q "$v" "$SRC/man/strix-amdgpu.8" || MISSING="$MISSING $v"; done
t "every STRIX_ setting is in the man page:$MISSING" same "$MISSING" ""

echo "== files-only and make install"
newroot; run install --files-only
t "files-only install succeeds" rc 0
t "files-only installs the firmware entry point" exists "$ROOT/usr/local/libexec/gpufw.py"
t "files-only installs the shared Python check" exists "$ROOT/usr/local/libexec/python.sh"
t "the installed launcher imports its modules" "$ROOT/usr/local/sbin/gpufw" --version
t "files-only puts the tool in place" exists "$ROOT/usr/local/sbin/strix-amdgpu"
t "files-only does not touch firmware" absent "$ROOT/$FW"
run status
t "status says files only" has "yes (files)"
run uninstall
t "files-only uninstall" rc 0
t "files-only uninstall leaves nothing" same "$(nfiles "$ROOT")" 0
newroot; XENV="STRIX_PCI_FILE=$FX/pci-nvidia.txt"; run install --files-only
t "files-only works on any machine (staging)" rc 0
for mk in bmake gmake; do
	command -v $mk >/dev/null 2>&1 || continue
	D=$T/destdir-$mk
	OUT=$(cd "$SRC" && env STRIX_ROOT= $mk -s install DESTDIR="$D" 2>&1); RC=$?
	t "$mk install DESTDIR stages a tree" rc 0
	t "$mk staged tool" exists "$D/usr/local/sbin/strix-amdgpu"
	t "$mk staged man page" exists "$D/usr/local/share/man/man8/strix-amdgpu.8"
	OUT=$(cd "$SRC" && env STRIX_ROOT= $mk -s uninstall DESTDIR="$D" 2>&1); RC=$?
	t "$mk uninstall DESTDIR" rc 0
	t "$mk uninstall leaves no files" same "$(nfiles "$D")" 0
done

echo "== one definition: archive checks, size cap, ARCH"
t "the archive-name check is written once" same "$(grep -lF 'A-Za-z0-9._+-][A-Za-z0-9._/+-]*$' "$SRC/install.sh" "$SRC"/tools/strix-amdgpu "$SRC"/tools/lib/*.sh "$SRC"/tools/providers/*.sh | wc -l | tr -d ' ')" 1
t "the download size cap is written once" same "$(grep -l 'ulimit -f' "$SRC/install.sh" "$SRC"/tools/strix-amdgpu "$SRC"/tools/lib/*.sh "$SRC"/tools/providers/*.sh | wc -l | tr -d ' ')" 1
t "the ARCH default (uname -m) is written once outside the kernel provider" same "$(grep -l 'uname -m' "$SRC/Makefile" "$SRC/install.sh" "$SRC"/tools/*.sh "$SRC"/tools/strix-amdgpu "$SRC"/tools/lib/*.sh | wc -l | tr -d ' ')" 1
# the shared helper itself: a good archive passes, each kind of hostile archive is named
mkdir -p "$T/ar/good/usr/local/sbin"; echo ok > "$T/ar/good/usr/local/sbin/x"; tar -cf "$T/ar/good.tar" -C "$T/ar/good" usr
t "archive helper: a good archive passes" sh -c ". '$SRC/tools/lib/archive.sh'; archive_listing_ok '$T/ar/good.tar'"
for kind in dotdot absolute symlink hardlink newline space fifo; do
	python3 -I "$SRC/tests/py/mkhostile.py" $kind "$T/ar/$kind.tar"
	t "archive helper: $kind archive refused" sh -c ". '$SRC/tools/lib/archive.sh'; ! archive_listing_ok '$T/ar/$kind.tar'"
	sh -c ". '$SRC/tools/lib/archive.sh'; archive_listing_ok '$T/ar/$kind.tar'; echo \$ARCHIVE_WHY" > "$T/ar/$kind.why"
done
t "archive helper: a dotdot archive and a symlink archive give different reasons" test "$(cat "$T/ar/dotdot.why")" != "$(cat "$T/ar/symlink.why")" -a -s "$T/ar/dotdot.why" -a -s "$T/ar/symlink.why"
# a hostile source archive reaches the same helper through the tool
newroot; cp_server; cp "$T/ar/dotdot.tar" "$T/srv/src/src.txz"
sz=$(wc -c < "$T/srv/src/src.txz" | tr -d ' '); h=$(sha256 -q "$T/srv/src/src.txz")
cp_stage; sed -i.bak "s/^src .*/src $sz $h src.txz/" "$T/st/usr/local/share/strix-amdgpu/kmods.index"
OUT=$(env $BASEENV STRIX_URL=file://$T/srv STRIX_KERNEL_FILE=$KFX/kernel-newk.txt STRIX_ROOT=$ROOT "$T/st/usr/local/sbin/strix-amdgpu" install 2>&1); RC=$?
t "hostile source archive: refused (4)" rc 4
t "hostile source archive: says unsafe names" has "unsafe names"
# ARCH comes from the environment, the command line or uname, normalised, under every make
for mk in make bmake gmake; do
	command -v $mk >/dev/null 2>&1 || continue
	OUT=$(cd "$SRC" && ARCH=amd64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch 2>&1); RC=$?; t "$mk: ARCH only in the environment is honoured (amd64)" same "$OUT" amd64
	OUT=$(cd "$SRC" && ARCH=arm64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch 2>&1); RC=$?; t "$mk: ARCH only in the environment is honoured (arm64)" same "$OUT" arm64
	OUT=$(cd "$SRC" && ARCH=amd64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch ARCH=arm64 2>&1); RC=$?; t "$mk: the command line beats the environment" same "$OUT" arm64
	OUT=$(cd "$SRC" && ARCH=aarch64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch 2>&1); RC=$?; t "$mk: aarch64 is normalised to arm64" same "$OUT" arm64
	OUT=$(cd "$SRC" && ARCH=x86_64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch 2>&1); RC=$?; t "$mk: x86_64 is normalised to amd64" same "$OUT" amd64
	OUT=$(cd "$SRC" && ARCH=sparc64 env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL $mk arch 2>&1); RC=$?; t "$mk: an unknown ARCH is refused" test "$RC" -ne 0
	t "$mk: the refusal says what is accepted and what to run" has "ARCH=amd64 or ARCH=arm64"
done
OUT=$(cd "$SRC" && env -u ARCH sh tools/arch.sh 2>&1); RC=$?
t "arch.sh with no ARCH uses this machine" test -n "$OUT" -a "$RC" = 0

echo "== drift and hygiene"
t "mock manifest file lines match tools/mkfw.sh" same "$(sh "$SRC/tools/mkfw.sh" manifest)" "$(awk '$1=="file"||$1=="optional"' "$STAGE/share/strix-amdgpu/devices.manifest")"
t "man page lints clean" mandoc -T lint "$SRC/man/strix-amdgpu.8"
t "no firmware blob is committed" test -z "$(cd "$SRC" && git ls-files '*.bin' 2>/dev/null)"

echo
echo "arch under test: $ARCH"
echo "passed $PASS, failed $FAILN"
[ "$FAILN" = 0 ]
