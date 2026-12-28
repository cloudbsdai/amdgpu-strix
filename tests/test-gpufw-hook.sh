#!/bin/sh
# test-gpufw-hook.sh [BUILDDIR]: the attach-time trigger. A fake devd event drives the shipped
# devd rule, the boot hook runs the shipped rc script's command, and gpufw, the kernel loader and
# the network are all stand-ins from tests/providers (a tracing gpufw, a fake kld that remembers
# what it loaded, a fake fetch source, a fake network). Nothing is loaded and nothing is fetched
# from the network. Scratch is BUILDDIR/tmp. Not for root.
# SPDX-License-Identifier: BSD-2-Clause
set -u
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
SRC=$(cd "$(dirname "$0")/.." && pwd)
BUILD=$(cd "${STRIX_BUILD:-${1:-$SRC/build}}" && pwd) || exit 2
[ "$(id -u)" != 0 ] || { echo "run the tests as a normal user, not root" >&2; exit 2; }
FX=$SRC/tests/fixtures
ARCH=$(sh "$SRC/tools/arch.sh") || exit 2
STAGE=$BUILD/stage/usr/local
SERVER=$BUILD/server
TOOL=$STAGE/sbin/strix-amdgpu
T=$BUILD/tmp/gh.$$
mkdir -p "${T:?}/tmp"
trap 'chmod -R u+w "${T:?}" 2>/dev/null; rm -rf "${T:?}"' EXIT
export TMPDIR=$T/tmp
KFX=$T/kfx; mkdir -p "$KFX"
sed -e "s/^ARCH=.*/ARCH=$ARCH/" "$FX/kernel-match.txt" > "$KFX/kernel-match.txt"
PASS=0 FAILN=0 N=0
t() { _d=$1; shift; if "$@"; then PASS=$((PASS + 1)); else FAILN=$((FAILN + 1)); echo "FAIL: $_d"; echo "      rc=${RC:-} out: $(printf '%s' "${OUT:-}" | head -c 700 | tr '\n' '|')"; fi; }
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
rc() { [ "$RC" = "$1" ]; }
exists() { [ -e "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
same() { [ "$1" = "$2" ]; }
FW=boot/firmware/amdgpu
BASEENV="STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_KMOD=mock STRIX_PROVIDER_KLD=fake STRIX_PROVIDER_PANEL=mock STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$KFX/kernel-match.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console STRIX_KLD_LOG=$T/kld.log STRIX_KLD_STATE=$T/kld.state STRIX_SEQ_LOG=$T/seq.log STRIX_PROVIDER_FETCH=fakesrc FAKE_SRC=$T/fwsrc STRIX_PROVIDER_NET=fake STRIX_GPUFW=$SRC/tests/providers/gpufw.trace.sh STRIX_GPUFW_REAL=$STAGE/sbin/gpufw"
XENV=
mkdir -p "$T/fwsrc"; cp "$SERVER"/firmware/*.bin "$T/fwsrc/"
. "$SRC/tests/fixture-python.sh"
newroot() { N=$((N + 1)); ROOT=$T/r$N; target_python; initial=$(find "$ROOT" | sort); XENV=; : > "$T/console"; : > "$T/seq.log"; rm -f "${T:?}/kld.log" "${T:?}/kld.state"; cp "$SERVER"/firmware/*.bin "$T/fwsrc/"; }
run() { OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT "$TOOL" "$@" 2>&1); RC=$?; }
installed() { # a fresh root with the package installed; the logs start empty
	newroot; run install
	[ "$RC" = 0 ] || { echo "setup failed (install rc=$RC): $OUT" >&2; exit 2; }
	: > "$T/seq.log"; rm -f "${T:?}/kld.log" "${T:?}/kld.state"
	mkdir -p "$ROOT/var/run"; : > "$ROOT/var/run/strix_amdgpu.boot-done"   # a booted system: the rc script has run
}
seqhas() { grep -qE -- "$1" "$T/seq.log"; }
seqnot() { ! seqhas "$1"; }
not() { ! "$@"; }
loads() { [ -f "$T/kld.log" ] && wc -l < "$T/kld.log" | tr -d ' ' || echo 0; }
# words: the sequence log reduced to what ran, in order: verify, fetch, load
words() { awk '/^gpufw /{ for (i = 2; i <= NF; i++) if ($i == "verify" || $i == "fetch") { printf "%s ", $i; break } } /^kldload/{ printf "load " } END { print "" }' "$T/seq.log" | sed 's/ $//'; }


# Base FreeBSD has no Python. Exercise each public path without a package manager.
base=/bin:/usr/bin:/sbin:/usr/sbin
no_python() {
	newroot
	OUT=$(env $BASEENV PATH=$base STRIX_ROOT=$ROOT "$@" </dev/null 2>&1); RC=$?
	t "$* explains the Python prerequisite" has "install -y python3"
	t "$* refuses without writing" test "$RC" != 0 -a "$(find "$ROOT" | sort)" = "$initial"
}
no_python sh "$SERVER/install.sh" --dry-run
no_python "$TOOL" install --dry-run
no_python "$TOOL" firmware
no_python "$TOOL" attach
no_python "$TOOL" load --fetch
no_python "$TOOL" hook vendor 0x1002 device 0x150e class 0x030000
no_python "$STAGE/sbin/gpufw" verify
no_python "$STAGE/sbin/gpufw" fetch
t "gpufw exits 1 without Python" rc 1
t "gpufw gives the exact install command" same "$OUT" "gpufw requires Python 3.9 or newer. Run: pkg install -y python3"
# A fake pkg records the requested target and fails. No installer may continue.
mkdir "$T/pkg-bin"
cat > "$T/pkg-bin/pkg" <<'PKG'
#!/bin/sh
echo "$*" > "$PKG_LOG"
exit 1
PKG
chmod +x "$T/pkg-bin/pkg"
pkg_target() {
	newroot
	: > "$T/pkg.log"
	OUT=$(env $BASEENV PATH=$T/pkg-bin:$base STRIX_ROOT=$ROOT PKG_LOG=$T/pkg.log "$@" --yes 2>&1); RC=$?
	t "$* targets the selected root" same "$(cat "$T/pkg.log")" "-r $ROOT install -y python3"
	t "$* stops on package failure" test "$RC" != 0 -a "$(find "$ROOT" | sort)" = "$initial"
}
pkg_target sh "$SERVER/install.sh"
pkg_target "$TOOL" install
# An alternate system can lack Python even when the running host has it.
newroot
: > "$T/pkg.log"
OUT=$(env PATH="$T/pkg-bin:$PATH" STRIX_ROOT=$ROOT STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_URL=file://$SERVER PKG_LOG=$T/pkg.log sh "$SERVER/install.sh" --yes 2>&1); RC=$?
t "host Python cannot satisfy a target system dependency" same "$(cat "$T/pkg.log")" "-r $ROOT install -y python3"

without_python() {
	installed
	: > "$T/pkg.log"
	: > "$ROOT/var/db/strix-amdgpu/boot-guard"
	OUT=$(env $BASEENV PATH=$T/pkg-bin:$base STRIX_ROOT=$ROOT PKG_LOG=$T/pkg.log "$@" 2>&1); RC=$?
	t "$* uninstalls without Python" rc 0
	t "$* leaves pkg alone" test ! -s "$T/pkg.log"
	t "$* removes guard" absent "$ROOT/var/db/strix-amdgpu/boot-guard"
	t "$* removes service" absent "$ROOT/usr/local/etc/rc.d/strix_amdgpu"
}
without_python sh "$SERVER/install.sh" --uninstall --yes
without_python "$TOOL" uninstall
newroot
for harness in 0 1; do
	OUT=$(env STRIX_TEST_HARNESS=$harness STRIX_ROOT=$ROOT PATH=$T/pkg-bin:$PATH PKG_LOG=$T/pkg.log "$TOOL" install --dry-run 2>&1); RC=$?
	t "missing target package (harness=$harness)" has "Python 3.9"
done
for version in 3.8 3.9 3.10; do
	ln -sf "$T/packages/interpreter" "$ROOT/usr/local/bin/python$version"
	ln -sf "python$version" "$ROOT/usr/local/bin/python3"
	printf '#!/bin/sh\necho %s.0\n' "$version" > "$T/pkg-bin/pkg"
	OUT=$(env $BASEENV PATH=$T/pkg-bin:$PATH STRIX_ROOT=$ROOT "$TOOL" install --dry-run 2>&1); RC=$?
	case $version in
	3.8) t "reject old target" rc 3 ;;
	*) t "accept target $version" rc 0 ;;
	esac
done
t "target was never executed" absent "$T/ran-target"

# Redirect only the reference rc service. Run the packaged hook unchanged.
mkdir -p "$ROOT/etc/rc.conf.d"
. "$SRC/tests/fixture-rc.sh"
compare_rc() {
	OUT=$(env $BASEENV STRIX_ROOT=$ROOT sh "$TOOL" hook vendor 0x1002 device 0x150e class 0x030000 2>&1)
	if STRIX_ROOT=$ROOT sh "$T/service" start 2>&1 | grep -q '^enabled '; then state=on; else state=off; fi
	t "$1 rc result" same "$state" "$2"
	t "$1 devd agrees with rc" has "enable=$state,"
}
conf=$ROOT/etc/rc.conf
printf 'strix_amdgpu_enable=YES\nif false; then\n strix_amdgpu_enable=NO\nfi\n' > "$conf"
compare_rc conditional-off on
sed 's/YES/TMP/;s/NO/YES/;s/TMP/NO/' "$conf" > "$conf.new"
mv "$conf.new" "$conf"
compare_rc conditional-on off
printf 'strix_amdgpu_enable=YES\nstrix_amdgpu_enable=NO\n' > "$conf"
compare_rc repeated off
echo strix_amdgpu_enable=YES > "$ROOT/etc/rc.conf.local"
compare_rc local on
echo strix_amdgpu_enable=NO > "$ROOT/etc/rc.conf.local"
compare_rc local-off off
echo strix_amdgpu_enable=YES > "$ROOT/etc/rc.conf.d/strix_amdgpu"
compare_rc override on
rm "$ROOT/etc/rc.conf.d/strix_amdgpu"
echo rc_conf_files=/etc/site.conf >> "$conf"
echo strix_amdgpu_enable=YES > "$ROOT/etc/site.conf"
OUT=$(env $BASEENV STRIX_ROOT=$ROOT "$TOOL" hook vendor 0x1002 device 0x150e class 0x030000 2>&1)
t "rc.conf can add a second pass of configuration files" has "enable=on,"

installed
rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=file://$SERVER/firmware/@NAME@ STRIX_PROVIDER_FETCH=fetch"
run load --fetch
t "local URL repairs without a route" same "$(words)" "verify fetch verify load"
t "package selects its provider" seqhas "gpufw .*--provider amdgpu"
RULE=$SRC/devd/strix-amdgpu.conf
rule_action() { sed -n 's/^[[:space:]]*action "\(.*\)";$/\1/p' "$RULE"; }
rule_matches() { # rule_matches VENDOR CLASS DEVNAME: do the rule's own lines accept this event (a regex must match the whole value, as in devd)
	_mv=$(sed -n 's/^[[:space:]]*match "vendor" "\(.*\)";$/\1/p' "$RULE"); _mc=$(sed -n 's/^[[:space:]]*match "class" "\(.*\)";$/\1/p' "$RULE")
	_md=$(sed -n 's/^[[:space:]]*device-name "\(.*\)";$/\1/p' "$RULE")
	printf '%s\n' "$1" | grep -Eq "^($_mv)\$" && printf '%s\n' "$2" | grep -Eq "^($_mc)\$" && printf '%s\n' "$3" | grep -Eq "^($_md)\$"
}
run_event() { # run_event EVENTFILE: what devd does: match the event, expand the rule's action, run it
	vendor= device= class= devname=
	while IFS='=' read -r _k _v; do case $_k in vendor) vendor=$_v ;; device) device=$_v ;; class) class=$_v ;; device-name) devname=$_v ;; esac; done < "$1"
	if ! rule_matches "$vendor" "$class" "$devname"; then OUT="devd: the rule does not match this event"; RC=0; return 0; fi
	_a=$(rule_action)
	case $_a in "" | *'
'*) OUT="the rule has no single action line"; RC=99; return 0 ;; esac
	case $_a in "/usr/local/sbin/strix-amdgpu "*) ;; *) OUT="the rule's action does not start with the installed tool: $_a"; RC=99; return 0 ;; esac
	_a=$TOOL${_a#/usr/local/sbin/strix-amdgpu}
	_a=$(printf '%s\n' "$_a" | sed -e "s|\$vendor|$vendor|g" -e "s|\$device|$device|g" -e "s|\$class|$class|g")
	case $_a in *'$'*) OUT="the action still has an unexpanded variable: $_a"; RC=99; return 0 ;; esac
	OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT sh -c "$_a" 2>&1); RC=$?
}
no_pci_address() { ! grep -Eq '(pci[0-9]+:[0-9]+:[0-9]+:[0-9]+|[0-9a-f]{2,4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]|@pci[0-9])' "$@"; }

echo "== devd rule: what it matches"
t "the rule matches vendor 0x1002" grep -q 'match "vendor" "0x1002"' "$RULE"
t "the rule matches the display class" grep -Eq 'match "class" "0x03' "$RULE"
t "the rule is an attach rule (the kernel's event when vgapci attaches), not a nomatch" grep -q '^attach' "$RULE"
t "the rule has no nomatch: vgapci attaches to every display device, so a nomatch never comes" not grep -q '^nomatch' "$RULE"
t "the rule names the vgapci device" grep -q 'device-name "vgapci' "$RULE"
t "the tool names the AMD vendor ID" sh -c "grep -q '^AMD_VENDOR_ID=1002 AMD_VENDOR_HEX=0x1002' '$SRC/tools/lib/lib.sh'"
t "the rule's vendor is the AMD vendor ID the tool names once" same "$(sed -n 's/^[[:space:]]*match "vendor" "\(.*\)";$/\1/p' "$RULE")" "$(sed -n 's/^AMD_VENDOR_ID=[0-9a-f]* AMD_VENDOR_HEX=\(0x[0-9a-f]*\).*/\1/p' "$SRC/tools/lib/lib.sh")"
t "no bare AMD vendor ID in strix-amdgpu" not grep -q '1002' "$SRC/tools/strix-amdgpu"
t "the attach event recorded from a real host (devinfo -v) matches the rule" rule_matches "$(sed -n 's/^vendor=//p' "$FX/devd-attach-vgapci.txt")" "$(sed -n 's/^class=//p' "$FX/devd-attach-vgapci.txt")" "$(sed -n 's/^device-name=//p' "$FX/devd-attach-vgapci.txt")"
t "a display device of another vendor does not match" not rule_matches 0x10de 0x030000 vgapci0
t "an AMD audio function does not match" not rule_matches 0x1002 0x040300 vgapci0
t "a device that is not vgapci does not match" not rule_matches 0x1002 0x030000 drmn0
t "no PCI address in the rule, the tools or the rc script" no_pci_address "$RULE" "$SRC/tools/strix-amdgpu" "$SRC/tools/gpufw" "$SRC/rc.d/strix_amdgpu"

installed
invalid_event() {
	run hook "$@"
	t "invalid event ($*): usage" rc 2
	t "invalid event ($*): no firmware or loader calls" same "$(words)" ""
}
invalid_event vendor 0x1002 device 0x150e
invalid_event device 0x150e class 0x030000
invalid_event vendor 0x1002 class 0x030000
invalid_event vendor 0x1002 device 0x150e class 0x030000 device 0x150e
run hook vendor 0x1002 device 0x150e class 0x040300
t "audio is ignored" rc 0
t "audio runs neither gpufw nor loader" same "$(words)" ""
sed 's/0x150e/0xffff/g' "$FX/pci-strix.txt" > "$T/unknown"
installed; XENV="STRIX_PCI_FILE=$T/unknown"
run_event "$FX/devd-event-nosuchset.txt"
t "unknown live card refused" rc 3
t "one no-set for unknown live card" same "$(printf '%s\n' "$OUT" | grep -c no-set)" 1
t "unknown live card never loads" same "$(loads)" 0

echo "== devd rule: a device with a firmware set"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
run_event "$FX/devd-event-strix.txt"
t "the event succeeds" rc 0
t "gpufw ran for the device the event named" seqhas '--id 1002:150e verify'
t "the missing file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
t "the driver was loaded once" same "$(loads)" 1
t "the same order as at boot: verify, fetch, verify, load" same "$(words)" "verify fetch verify load"
installed
run_event "$FX/devd-event-strix.txt"
t "a clean set: the event succeeds" rc 0
t "a clean set: verify, then load, with no fetch (no network access for a card that is fine)" same "$(words)" "verify load"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"; run_event "$FX/devd-event-strix.txt"
t "a missing file and no network: the event is refused (5), named no-network" rc 5
t "a missing file and no network: the reason is named" has "no-network"
t "a missing file and no network: no fetch was tried" same "$(words)" "verify"

echo "== devd rule: a device with no firmware set"
installed
run_event "$FX/devd-event-nosuchset.txt"
t "an ID with no set is refused (3)" rc 3
t "the refusal names the reason" has "no-set"
t "the refusal names the device" has "1002:ffff"
t "one refusal line, not a stream" same "$(printf '%s\n' "$OUT" | grep -c '1002:ffff')" 1
t "nothing was loaded" same "$(loads)" 0
t "no kernel load was even attempted" seqnot '^kldload'

echo "== devd rule: a device that is not AMD"
installed
run_event "$FX/devd-event-nonamd.txt"
t "the rule does not match another vendor" has "does not match"
t "gpufw never ran" same "$(grep -c '^gpufw' "$T/seq.log")" 0
t "nothing was loaded" same "$(loads)" 0

# ---- the boot hook: the order is fixed ------------------------------------------------------
# verify (every file of the device's set is re-hashed); a missing or wrong file triggers one fetch,
# only with the network up; verify again; only a clean verify lets the driver load.
RC_SCRIPT=$SRC/rc.d/strix_amdgpu
rc_args() { sed -n 's|^[[:space:]]*/usr/local/sbin/strix-amdgpu \(.*\)$|\1|p' "$RC_SCRIPT"; }
boot() { # run the command the rc script runs
	OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT sh -c "$TOOL $(rc_args)" 2>&1); RC=$?
}
order_ok() { printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) if ($i == "load" && (i == 1 || $(i - 1) != "verify")) bad = 1 } END { exit bad }'; }
refused_quietly() { [ "$(loads)" = 0 ] && ! grep -q "^kldload" "$T/seq.log"; }

echo "== boot hook: a good set"
installed; boot
t "a clean set loads (0)" rc 0
t "verify, then load" same "$(words)" "verify load"
t "no fetch for a clean set" seqnot ' fetch'
t "one load" same "$(loads)" 1

echo "== boot hook: a file to repair"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; boot
t "a missing file: repaired and loaded (0)" rc 0
t "a missing file: verify, fetch, verify, load" same "$(words)" "verify fetch verify load"
t "a missing file: it is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
installed; printf 'X' | dd of="$ROOT/$FW/gc_11_5_0_me.bin" bs=1 seek=3 conv=notrunc 2>/dev/null; boot
t "a wrong file (sha256): repaired and loaded (0)" rc 0
t "a wrong file: verify, fetch, verify, load" same "$(words)" "verify fetch verify load"
installed; head -c 100 "$ROOT/$FW/gc_11_5_0_me.bin" > "$T/trunc"; cat "$T/trunc" > "$ROOT/$FW/gc_11_5_0_me.bin"; boot
t "a truncated file: repaired and loaded (0)" rc 0
t "a truncated file: the repaired file is the pinned one" same "$(sha256 -q "$ROOT/$FW/gc_11_5_0_me.bin")" "$(sha256 -q "$SERVER/firmware/gc_11_5_0_me.bin")"
installed; echo extra > "$ROOT/$FW/not-in-the-manifest.bin"; echo evil > "$T/fwsrc/not-in-the-manifest.bin"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; boot
t "a file outside the manifest: left alone, boot succeeds (0)" rc 0
t "a file outside the manifest: content untouched" same "$(cat "$ROOT/$FW/not-in-the-manifest.bin")" extra

echo "== boot hook: refusals"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin" "${T:?}/fwsrc/gc_11_5_0_me.bin"; boot
t "the source lacks a file: refused (5)" rc 5
t "the source lacks a file: named source-missing" has "source-missing"
t "the source lacks a file: names the file" has "gc_11_5_0_me.bin"
t "the source lacks a file: verify then fetch, no load" same "$(words)" "verify fetch"
t "the source lacks a file: nothing loaded" refused_quietly
t "the source lacks a file: the operator is told on the console" grep -q "gc_11_5_0_me.bin" "$T/console"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"; boot
t "no network while a file is missing: refused (5)" rc 5
t "no network: named no-network" has "no-network"
t "no network: verify only, no fetch tried" same "$(words)" "verify"
t "no network: nothing loaded" refused_quietly
installed; printf 'X' | dd of="$ROOT/$FW/gc_11_5_0_me.bin" bs=1 seek=3 conv=notrunc 2>/dev/null; H=$(sha256 -q "$ROOT/$FW/gc_11_5_0_me.bin"); XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"; boot
t "no network, a corrupt file: refused (5)" rc 5
t "no network, a corrupt file: the file is not touched" same "$(sha256 -q "$ROOT/$FW/gc_11_5_0_me.bin")" "$H"
installed; mv "$ROOT/$FW" "$T/realfw$N"; ln -s "$T/realfw$N" "$ROOT/$FW"; boot
t "a symlinked firmware directory: refused (4)" rc 4
t "a symlinked firmware directory: named symlink" has "symlink"
t "a symlinked firmware directory: nothing loaded" refused_quietly
installed; OUT=$(env $BASEENV STRIX_UID=1001 sh -c "$TOOL $(rc_args)" 2>&1); RC=$?   # no scratch root: need_root applies, and refuses before anything else
t "a non-root run: refused (3)" rc 3
t "a non-root run: says root is needed" has "must run as root"
t "a non-root run: gpufw never ran" same "$(grep -c '^gpufw' "$T/seq.log")" 0
t "a non-root run: nothing loaded" refused_quietly

echo "== boot hook: a second run"
installed; boot; boot
t "the second run succeeds (0)" rc 0
t "the second run does not load again" same "$(loads)" 1
t "the second run says the driver is already loaded" has "already loaded"

echo "== boot hook: amdgpu is never in kld_list; the load never runs before a clean verify"
boots_amdgpu() { # boots_amdgpu PATH...: some file under PATH puts amdgpu in kld_list or loads it from loader.conf
	[ -n "$(find "$@" -type f -exec grep -lE '^[[:space:]]*(kld_list[+]?=.*amdgpu|amdgpu_load=)' {} + 2>/dev/null)" ]
}
t "no shipped file puts amdgpu in kld_list or loads it from loader.conf" not boots_amdgpu "$BUILD/stage" "$SRC/rc.d" "$SRC/devd" "$SRC/firmware"
mkdir -p "$T/bad1" "$T/bad2" "$T/bad3"
printf 'kld_list="i915kms amdgpu"\n' > "$T/bad1/rc.conf"; printf 'kld_list+=" amdgpu"\n' > "$T/bad2/rc.conf"; printf 'amdgpu_load="YES"\n' > "$T/bad3/loader.conf"
t "the check catches kld_list=" boots_amdgpu "$T/bad1"
t "the check catches kld_list+=" boots_amdgpu "$T/bad2"
t "the check catches amdgpu_load in loader.conf" boots_amdgpu "$T/bad3"
t "order check: verify then load is fine" order_ok "verify load"
t "order check: verify, fetch, verify, load is fine" order_ok "verify fetch verify load"
t "order check: load before any verify is caught" not order_ok "load verify"
t "order check: a load after a fetch with no verify is caught" not order_ok "verify fetch load"
rm -rf "${T:?}/mut"; cp -R "$BUILD/stage" "$T/mut"
awk '/^\tfw_attach$/ { next } { print } /^\t+kld_load \|\|/ { print "\tfw_attach" }' "$TOOL" > "$T/mut/usr/local/sbin/strix-amdgpu"
installed
OUT=$(env $BASEENV STRIX_ROOT=$ROOT sh -c "$T/mut/usr/local/sbin/strix-amdgpu $(rc_args)" 2>&1); RC=$?
t "the mutated tool did load before it verified" same "$(words)" "load verify"
t "the order check catches the mutated tool" not order_ok "$(words)"

# ---- the installer has one fetch path: gpufw, with the one manifest ---------------------------
echo "== installer: one firmware fetch path"
GOLDEN=$FX/install-dry-run.expected
dry_install() { # the dry-run output with the scratch paths and the architecture named generically
	newroot; run --dry-run install
	OUT=$(printf '%s\n' "$OUT" | sed -e "s|$ROOT|ROOTDIR|g" -e "s|module for $ARCH kernel|module for ARCH kernel|")
}
dry_install
t "install --dry-run output is what it was before gpufw" same "$OUT" "$(cat "$GOLDEN")"
t "install --dry-run wrote nothing" same "$(find "$ROOT" | sort)" "$initial"
t "install --dry-run ran gpufw to check the source" seqhas '^gpufw .*fetch'
newroot; run install
t "install succeeds (0)" rc 0
t "install fetched the firmware with gpufw, one run" same "$(grep -c '^gpufw .*fetch' "$T/seq.log")" 1
t "install placed the firmware" exists "$ROOT/$FW/gc_11_5_0_pfp.bin"
t "install left no staging directory in the firmware directory" same "$(ls -A "$ROOT/$FW" | grep -c '^\.gpufw')" 0
: > "$T/seq.log"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; run firmware
t "firmware command: repaired (0)" rc 0
t "firmware command: gpufw fetched" seqhas '^gpufw .*fetch'
t "firmware command: the file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
t "strix-amdgpu has no firmware fetch of its own" not grep -Eq 'fetch_verified[^#]*firmware|fetch_url "\$\(fw_url' "$SRC/tools/strix-amdgpu"
t "one manifest: the installed gpufw manifest lists the files of the line manifest" same "$(grep -c '"sha256"' "$STAGE/share/gpufw/manifests/amdgpu.json")" "$(awk '$1=="file"||$1=="optional"' "$STAGE/share/strix-amdgpu/devices.manifest" | wc -l | tr -d ' ')"

# ---- review hold: uninstall after an attach fetch, --from-dir, a second card, the shim, no vendor in the tool ----
echo "== attach records what it fetches; --from-dir; a second card"
installed
lockfile=$ROOT/$FW/.gpufw.lock
(
	exec 9>>"$lockfile"
	python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)' || exit 1
	ln "$lockfile" "$T/original" || exit 1
	run uninstall
	[ "$RC" = 6 ] && [ "$lockfile" -ef "$T/original" ] && exists "$ROOT/$FW/gc_11_5_0_me.bin"
)
t "uninstall refuses a held firmware lock and preserves its inode and payload" same "$?" 0
run uninstall
t "uninstall after release preserves the lock inode" test "$lockfile" -ef "$T/original"
nfiles() { find "$1" -type f ! -path "$1/boot/firmware/amdgpu/.gpufw.lock" ! -path '*/var/db/strix-amdgpu/*' | wc -l | tr -d ' '; }
installed; grep -v 'gc_11_5_0_me.bin' "$ROOT/var/db/strix-amdgpu/files" > "$T/files.new"; cp "$T/files.new" "$ROOT/var/db/strix-amdgpu/files"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
boot
t "attach repairs a file the install had not recorded (0)" rc 0
run uninstall
t "uninstall succeeds" rc 0
t "uninstall leaves no file an attach fetched" same "$(nfiles "$ROOT")" 0
installed; sed -i '' -e '/gc_11_5_0_me.bin/d' -e '/gc_11_5_0_rlc.bin/d' "$ROOT/var/db/strix-amdgpu/files"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin" "${ROOT:?}/$FW/gc_11_5_0_rlc.bin" "${T:?}/fwsrc/gc_11_5_0_rlc.bin"
boot
t "a fetch that fails for one file (5)" rc 5
t "a fetch that fails for one file still placed the other" exists "$ROOT/$FW/gc_11_5_0_me.bin"
run uninstall
t "uninstall leaves no file of a fetch that failed part way" same "$(nfiles "$ROOT")" 0
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; rm -rf "${T:?}/fwcopy"; mkdir "$T/fwcopy"; cp "$SERVER"/firmware/*.bin "$T/fwcopy/"; XENV="STRIX_URL=file://$T/nowhere"
run --from-dir "$T/fwcopy" load --fetch --auto
t "load --fetch --from-dir repairs from the directory (0)" rc 0
t "load --fetch --from-dir: the file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
t "load --fetch --from-dir: gpufw took the directory" seqhas '^gpufw .*--from .*fetch'
installed; boot; XENV=; rm -f "${T:?}/seq.log"; : > "$T/seq.log"
cat > "$T/event-second.txt" <<'EVT'
device-name=vgapci1
vendor=0x1002
device=0x7480
class=0x030000
EVT
run_event "$T/event-second.txt"
t "a second AMD card while amdgpu is loaded: its firmware is verified and fetched (0)" rc 0
t "a second card: gpufw ran for its device" seqhas '--id 1002:7480 verify'
t "a second card: its firmware is in place" exists "$ROOT/$FW/gc_11_0_2_pfp.bin"
t "a second card: the driver is not loaded again" same "$(loads)" 1

echo "== the fetcher shim"
SHIM=$STAGE/libexec/strix-amdgpu/gpufw-fetch.sh
shim() { # shim URL: run the shim on URL with the echo provider; DEST is T/shim.out
	rm -f "$T/shim.out"
	env STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_FETCH=echo STRIX_ROOT=$T/shimroot $XENV sh "$SHIM" "$1" "$T/shim.out" >/dev/null 2>&1; RC=$?
}
mkdir -p "$T/shimroot"
XENV="STRIX_FW_SRC_TEMPLATE=https://mirror.invalid/fw/@NAME@"; shim 'https://orig.invalid/a&b|c\d.bin'
t "the shim rewrites an address with the name untouched, whatever characters it has" same "$(cat "$T/shim.out" 2>/dev/null)" 'https://mirror.invalid/fw/a&b|c\d.bin'
XENV="STRIX_PROVIDER_FETCH=fetch"; shim "file://$T/no-such-file.bin"
t "real fetch reports an absent source through the shim" rc 2
XENV="STRIX_ECHO_STATUS=143"; shim https://x.invalid/a.bin
t "a transfer ended by a signal other than the size limit is a failed transfer (1), not oversize" rc 1
SIZE_LIMIT_STATUS=$(sh -c 'kill -s XFSZ $$' >/dev/null 2>&1; echo $?)
XENV="STRIX_ECHO_STATUS=$SIZE_LIMIT_STATUS"; shim https://x.invalid/a.bin
t "a transfer cut off by the size limit ends the shim as the size limit would" same "$RC" "$SIZE_LIMIT_STATUS"
XENV=

echo "== no vendor in the tool, no bare exit numbers in the glue"
t "the installed gpufw manifest is the provider's own file" exists "$STAGE/share/gpufw/manifests/amdgpu.json"
bare_numbers() { grep -nE '(die|exit|return) +[2-9][0-9]*( |$)|die +1( |$)' "$@"; }
FWFETCH=$(sed -n '/^fw_fetch_missing()/,/^fw_place()/p' "$SRC/tools/strix-amdgpu")
t "no bare exit number in gpufw.sh and the shim" not bare_numbers "$SRC/tools/lib/gpufw.sh" "$SRC/tools/lib/gpufw-fetch.sh"
printf '%s\n' "$FWFETCH" > "$T/fwfetch.txt"
t "the installer's fetch code was found to check" test -s "$T/fwfetch.txt"
t "no bare exit number in the installer's fetch" not bare_numbers "$T/fwfetch.txt"
EVENTS=$STAGE/libexec/strix-amdgpu/gpufw-events.py
printf '%s\n' '{"size": 3, "reason": "bad-sha256", "ok": false, "name": "x.bin", "event": "file", "action": "failed"}' '{"event":"summary","ok":false}' 'not json' '{"name":"y.bin","action":"placed","event":"file","ok":true,"reason":""}' > "$T/events.jsonl"
t "the events helper reads JSON in any key order and spacing, and skips what is not a file event" same "$(python3 -I -B "$EVENTS" < "$T/events.jsonl" | tr '\t' ',' | tr '\n' ';')" "x.bin,failed,bad-sha256,fail;y.bin,placed,-,ok;"
t "the manifests unit tests" python3 -I -B "$SRC/tests/py/gpufw_manifests_unit.py"

# ---- review hold 3 on fb8d6aa: the panel check, a second card, doas with a directory or a mirror, headers, constants ----
echo "== load with amdgpu already loaded still checks the panel"
guard_file() { printf 'state=unconfirmed\nreason=the panel check did not complete\ntime=2026-12-23T00:00:00Z\n' > "$ROOT/var/db/strix-amdgpu/boot-guard"; }
installed; boot; guard_file; run load
t "load with the driver loaded and a lit panel succeeds (0)" rc 0
t "load with the driver loaded says the panel is lit" has "panel is lit"
t "load with the driver loaded removes the unconfirmed boot guard" absent "$ROOT/var/db/strix-amdgpu/boot-guard"
t "load with the driver loaded loads nothing again" same "$(loads)" 1
guard_file; XENV="STRIX_MOCK_PANEL=dark"; run load
t "load with the driver loaded and a dark panel is refused (1)" rc 1
t "load with the driver loaded names the dark panel" has "stays dark"
t "load with the driver loaded records a dark guard" grep -q "state=dark" "$ROOT/var/db/strix-amdgpu/boot-guard"
t "the dark panel loaded nothing again" same "$(loads)" 1
installed; boot; XENV="STRIX_MOCK_PANEL=nodisplay"; run load
t "load with the driver loaded and no display connected succeeds (0), as a first load does" rc 0

echo "== a second card repairs the installed card's set too"
installed; printf 'X' | dd of="$ROOT/$FW/gc_11_5_0_me.bin" bs=1 seek=3 conv=notrunc 2>/dev/null
run_event "$T/event-second.txt"
t "an event for a second card with the installed set corrupt: loaded (0)" rc 0
t "the installed card's corrupt file is repaired" same "$(sha256 -q "$ROOT/$FW/gc_11_5_0_me.bin")" "$(sha256 -q "$SERVER/firmware/gc_11_5_0_me.bin")"
t "gpufw verified the installed card's set" seqhas '--id 1002:150e verify'
t "gpufw verified the second card's set" seqhas '--id 1002:7480 verify'
t "the driver loaded once" same "$(loads)" 1
t "the second card's firmware is in place" exists "$ROOT/$FW/gc_11_0_2_pfp.bin"
installed; printf 'X' | dd of="$ROOT/$FW/gc_11_5_0_me.bin" bs=1 seek=3 conv=notrunc 2>/dev/null; XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"
run_event "$T/event-second.txt"
t "a second card with the installed set corrupt and no network: refused" not rc 0
t "nothing was loaded on bad firmware" same "$(loads)" 0

echo "== doas: a directory or a mirror, with good files"
GPUFW_DOAS="STRIX_GPUFW=$SRC/tests/providers/gpufw.delegated.sh DOAS_USER=alice"
printf 'fetch=never\n' > "$T/caller.conf"
for caller in default config manifest; do
	installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
	XENV=$GPUFW_DOAS
	case $caller in
	config) XENV="$XENV GPUFW_CONFIG=$T/caller.conf" ;;
	manifest) XENV="$XENV GPUFW_MANIFEST=$T/caller.json" ;;
	esac
	run load --fetch
	t "doas $caller: load --fetch succeeds" rc 0
	t "doas $caller: package repairs before load" same "$(words)" "verify fetch verify load"
done
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="$GPUFW_DOAS STRIX_URL=file://$T/nowhere"
run --from-dir "$T/fwcopy" load --fetch --auto
t "doas load --fetch --from-dir repairs from the directory (0)" rc 0
t "doas load --fetch --from-dir: the file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
t "doas load --fetch --from-dir: no check call carries the directory" seqnot '^gpufw .*verify.*--from|^gpufw .*--from .*verify'
rm -rf "${T:?}/mirror"; mkdir "$T/mirror"; cp "$SERVER"/firmware/*.bin "$T/mirror/"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="$GPUFW_DOAS FAKE_SRC=$T/mirror STRIX_FW_URL=https://mirror.invalid/fw/@NAME@ STRIX_URL=file://$T/nowhere"
run load --fetch --auto
t "doas load --fetch with a STRIX_FW_URL mirror repairs from it (0)" rc 0
t "doas load --fetch with a mirror: the file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; cp "$SERVER"/firmware/*.bin "$T/mirror/"; printf 'tampered' > "$T/mirror/gc_11_5_0_me.bin"
XENV="$GPUFW_DOAS FAKE_SRC=$T/mirror STRIX_FW_URL=https://mirror.invalid/fw/@NAME@ STRIX_URL=file://$T/nowhere"; run load --fetch --auto
t "doas with a mirror that serves a wrong file: refused, the file is not used" not rc 0
t "doas with a wrong file from a mirror: nothing was placed" absent "$ROOT/$FW/gc_11_5_0_me.bin"
# under doas a caller cannot make root read a local file or ask an address it names without a file name in it
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="$GPUFW_DOAS STRIX_FW_URL=file://$T/mirror/@NAME@ STRIX_URL=file://$T/nowhere"; run load --fetch --auto
t "doas refuses a file:// mirror (2)" rc 2
t "doas names https as the rule" has "https"
t "doas with a file:// mirror: nothing was fetched" absent "$ROOT/$FW/gc_11_5_0_me.bin"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="$GPUFW_DOAS STRIX_FW_URL=https://mirror.invalid/fw/all.bin STRIX_URL=file://$T/nowhere"; run load --fetch --auto
t "doas refuses a mirror without @NAME@ (2)" rc 2
t "doas names @NAME@ as the rule" has "@NAME@"
cp "$SERVER"/firmware/*.bin "$T/mirror/"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="FAKE_SRC=$T/mirror STRIX_FW_URL=file://$T/mirror/@NAME@ STRIX_PROVIDER_FETCH=fetch STRIX_URL=file://$T/nowhere"; run load --fetch --auto
t "a user who is not delegated keeps the file:// mirror (0)" rc 0
XENV=

# ---- review hold 4 on 370ec5d: what a slow link fetched is kept, install stops on a stall and not in total ----
echo "== a fetch cut short keeps its verified files; install and firmware stop on a stall, boot keeps the total"
STAGING=var/db/strix-amdgpu/fw-staging/amdgpu
newroot; XENV="FAKE_FETCH_LOG=$T/fetch.log"; : > "$T/fetch.log"; run install
t "a clean install: rc 0" rc 0
TOTAL=$(wc -l < "$T/fetch.log" | tr -d ' ')
t "a clean install fetched files" sh -c "[ $TOTAL -gt 3 ]"
newroot; XENV="FAKE_FETCH_LOG=$T/fetch.log FAKE_FETCH_FAIL_AFTER=2"; : > "$T/fetch.log"; run install
t "a link that fails after two files: the install is refused (5)" rc 5
t "the two good files are kept in the staging directory" same "$(ls "$ROOT/$STAGING" 2>/dev/null | wc -l | tr -d ' ')" 2
t "the staging directory is private to the installer" sh -c "[ \"\$(stat -f %Lp '$ROOT/var/db/strix-amdgpu/fw-staging')\" = 700 ]"
t "nothing was placed in the firmware directory" absent "$ROOT/$FW/gc_11_5_0_me.bin"
XENV="FAKE_FETCH_LOG=$T/fetch.log"; : > "$T/fetch.log"; run install
t "the next run finishes the install: rc 0" rc 0
t "the next run fetched only what was missing" same "$(wc -l < "$T/fetch.log" | tr -d ' ')" "$((TOTAL - 2))"
t "the staging directory is gone after the placement" absent "$ROOT/var/db/strix-amdgpu/fw-staging"
newroot; XENV="FAKE_FETCH_LOG=$T/fetch.log FAKE_FETCH_FAIL_AFTER=2"; : > "$T/fetch.log"; run install
K=$(ls "$ROOT/$STAGING" | sed -n 1p); chmod u+w "$ROOT/$STAGING/$K"; printf 'X' >> "$ROOT/$STAGING/$K"
XENV="FAKE_FETCH_LOG=$T/fetch.log"; : > "$T/fetch.log"; run install
t "a kept file that no longer verifies is fetched again" same "$(wc -l < "$T/fetch.log" | tr -d ' ')" "$((TOTAL - 1))"
t "after a bad kept file the install is complete (0)" rc 0
newroot; XENV=; run install
t "install asks gpufw for the stall limit" grep -q -- '--fetch-limit stall' "$T/seq.log"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; : > "$T/seq.log"; boot
t "the boot attach ran a fetch" grep -q '^gpufw .* fetch' "$T/seq.log"
t "the boot attach keeps the total limit (no stall flag)" not grep -q -- '--fetch-limit stall' "$T/seq.log"

# ---- review hold 5 on a67dff5: uninstall removes the staging directory, the README says what a slow link needs ----
echo "== uninstall after an install that was cut short, and a slow link"
STATE_DIR=var/db/strix-amdgpu
newroot; XENV="FAKE_FETCH_LOG=$T/fetch.log FAKE_FETCH_FAIL_AFTER=2"; : > "$T/fetch.log"; run install
t "an install cut short keeps staged files (setup)" exists "$ROOT/$STATE_DIR/fw-staging/amdgpu"
XENV=; run uninstall
t "uninstall after a cut-short install: rc 0" rc 0
t "uninstall removes the staged firmware" absent "$ROOT/$STATE_DIR/fw-staging"
t "uninstall after a cut-short install leaves no state directory" absent "$ROOT/$STATE_DIR"
installed; mkdir -p "$ROOT/$STATE_DIR/fw-staging/amdgpu"; : > "$ROOT/$STATE_DIR/fw-staging/amdgpu/left.bin"; run uninstall
t "uninstall of a complete install also removes a staging directory" absent "$ROOT/$STATE_DIR"
t "the README says a slow link needs several boots and what to do" sh -c "tr '\\n' ' ' < '$SRC/README.md' | grep -q 'several boots' && grep -q 'fetch-limit stall' '$SRC/README.md'"
t "panel.dmesg.sh carries its licence lines" sh -c "head -12 '$SRC/tools/providers/panel.dmesg.sh' | grep -q 'SPDX-License-Identifier: BSD-2-Clause' && head -12 '$SRC/tools/providers/panel.dmesg.sh' | grep -q 'Copyright (c) 2026 REVYTECH, Inc.'"

# ---- review hold 5: the hook leaves boot to the rc script and respects strix_amdgpu_enable ----
echo "== the hook at boot: the rc variable, and the event that comes before the rc script"
installed; printf 'strix_amdgpu_enable="NO"\n' > "$ROOT/etc/rc.conf.d/strix_amdgpu"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; run_event "$FX/devd-event-strix.txt"
t "with strix_amdgpu_enable=NO the hook does nothing (0)" rc 0
t "with strix_amdgpu_enable=NO nothing is loaded" same "$(loads)" 0
t "with strix_amdgpu_enable=NO no firmware is fetched or checked" seqnot '^gpufw '
t "with strix_amdgpu_enable=NO the hook says why" has "strix_amdgpu_enable"
t "the hook records the event it received" has "hook event: vendor 0x1002 device 0x150e class 0x030000, enable=off, rc-done=yes"
installed; rm -f "${ROOT:?}/var/run/strix_amdgpu.boot-done"; run_event "$FX/devd-event-strix.txt"
t "an event before the rc script of this boot has run: the hook does nothing (0)" rc 0
t "an event before the rc script: nothing is loaded" same "$(loads)" 0
t "an event before the rc script: the hook says the rc script serves this boot" has "rc script"
boot
t "the rc script's attach loads the driver (setup)" same "$(loads)" 1
t "the rc script's attach leaves the mark that boot is done" exists "$ROOT/var/run/strix_amdgpu.boot-done"
installed; rm -f "${ROOT:?}/var/run/strix_amdgpu.boot-done"; XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; boot
t "a boot attach that fails leaves the mark too" exists "$ROOT/var/run/strix_amdgpu.boot-done"
# an install that was cut short names the files it kept
newroot; XENV="FAKE_FETCH_LOG=$T/fetch.log FAKE_FETCH_FAIL_AFTER=2"; : > "$T/fetch.log"; run install
t "the message for the failed transfer says the files fetched are kept" has "kept"

# ---- review hold 6 on b3d60cf: the boot attach keeps the library's cleanup; the rc variable in every place rc reads ----
echo "== the boot attach cleans up after itself; strix_amdgpu_enable wherever rc.conf.d keeps it"
workdirs() { ls -d "$T/tmp"/strix-amdgpu.* 2>/dev/null | wc -l | tr -d ' '; }
installed; rm -f "${ROOT:?}/var/run/strix_amdgpu.boot-done"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; XENV="STRIX_NET_DOWN=1 STRIX_FW_URL=https://mirror.invalid/@NAME@"; W0=$(workdirs); boot
t "a failed boot attach (5)" rc 5
t "a failed boot attach leaves no lock" absent "$ROOT/var/db/strix-amdgpu/lock"
t "a failed boot attach leaves no work directory" same "$(workdirs)" "$W0"
t "a failed boot attach records why for status" exists "$ROOT/var/db/strix-amdgpu/last_error"
t "a failed boot attach leaves the mark" exists "$ROOT/var/run/strix_amdgpu.boot-done"
installed; rm -f "${ROOT:?}/var/run/strix_amdgpu.boot-done"; W0=$(workdirs); boot
t "a boot attach that loads (0)" rc 0
t "a boot attach leaves no lock" absent "$ROOT/var/db/strix-amdgpu/lock"
t "a boot attach leaves no work directory" same "$(workdirs)" "$W0"
t "a boot attach leaves the mark" exists "$ROOT/var/run/strix_amdgpu.boot-done"
off_in() { # off_in PATH: strix_amdgpu_enable=NO in PATH below the root, YES in rc.conf.d: the event does nothing
	installed; mkdir -p "$(dirname "$ROOT/$1")"; printf 'strix_amdgpu_enable="NO"\n' > "$ROOT/$1"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; run_event "$FX/devd-event-strix.txt"
}
off_in usr/local/etc/rc.conf.d/strix_amdgpu
t "NO in /usr/local/etc/rc.conf.d/strix_amdgpu: nothing is loaded" same "$(loads)" 0
# a signal ends an attach as an exit does: no lock, no work directory, the mark
installed; rm -f "${ROOT:?}/var/run/strix_amdgpu.boot-done"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; W0=$(workdirs)
env $BASEENV STRIX_PROVIDER_FETCH=slow STRIX_SLOW_SECS=30 STRIX_ROOT=$ROOT "$TOOL" attach --auto --wait 60 > "$T/term.out" 2>&1 &
TP=$!
sleep 4; kill -0 "$TP" 2> /dev/null && RUNNING=1 || RUNNING=0
kill -TERM "$TP" 2> /dev/null; wait "$TP" 2> /dev/null; TRC=$?
t "the attach was still running when TERM came" same "$RUNNING" 1
t "the attach ended by TERM did not exit 0" not same "$TRC" 0
t "an attach ended by TERM leaves no lock" absent "$ROOT/var/db/strix-amdgpu/lock"
t "an attach ended by TERM leaves no work directory" same "$(workdirs)" "$W0"
t "an attach ended by TERM leaves the mark" exists "$ROOT/var/run/strix_amdgpu.boot-done"
installed; rm -f "$ROOT/etc/rc.conf.d/strix_amdgpu"; printf 'strix_amdgpu_enable="YES"\n' > "$ROOT/etc/rc.conf"; mkdir -p "$ROOT/etc/rc.conf.d/strix_amdgpu"; printf 'strix_amdgpu_enable="NO"\n' > "$ROOT/etc/rc.conf.d/strix_amdgpu/50-off"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; run_event "$FX/devd-event-strix.txt"
t "NO in a file below /etc/rc.conf.d/strix_amdgpu/: nothing is loaded" same "$(loads)" 0
installed; mkdir -p "$ROOT/usr/local/etc/rc.conf.d"; printf 'strix_amdgpu_enable="YES"\n' > "$ROOT/usr/local/etc/rc.conf.d/strix_amdgpu"; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"; run_event "$FX/devd-event-strix.txt"
t "YES in /usr/local/etc/rc.conf.d/strix_amdgpu: the hook acts" same "$(loads)" 1

echo "== headers and named exit numbers"
for f in tests/test-net-route.sh tests/py/gpufw_limits_unit.py tests/providers/fetch.echo.sh tests/providers/fetch.fakesrc.sh tests/providers/kld.fake.sh tests/providers/net.fake.sh tests/providers/gpufw.delegated.sh tests/py/gpufw_bigsource.py tests/py/gpufw_delegated.py tests/py/gpufw_events.py tests/py/gpufw_fixture.py tests/py/gpufw_get.py tests/py/gpufw_mutate.py tests/test-package.sh tests/test-release-blockers.sh tools/build.sh tools/providers/net.route.sh tools/lib/gpufw-events.py; do
	t "$f carries its SPDX line" sh -c "head -12 '$SRC/$f' | grep -q 'SPDX-License-Identifier: BSD-2-Clause'"
done
glue_numbers() { sed -n '/^fw_fetch_die()/,/^}/p;/^fw_fetch_missing()/,/^fw_place()/p;/^parse_hook()/,/^CMD=/p;/^cmd_hook()/,/^case \$CMD/p' "$SRC/tools/strix-amdgpu"; cat "$SRC/tools/lib/gpufw.sh" "$SRC/tools/lib/gpufw-fetch.sh"; }
glue_numbers > "$T/glue.txt"
t "no bare exit number in the glue, the shim, the hook and the installer's fetch" not grep -qE '(die|exit|return) +[1-9][0-9]*( |$)' "$T/glue.txt"
t "the shared exit names are defined once, in lib.sh" same "$(grep -rh "EXIT_USAGE=" "$SRC/tools" | wc -l | tr -d " ")" 1
t "STRIX_FWDIR's rule is in the manual page" sh -c "tr '\\n' ' ' < '$SRC/man/strix-amdgpu.8' | grep -q 'must end in .Pa /amdgpu'"

t "live evidence runner parses" sh -n "$SRC/tests/live/run.sh"
plan() { OUT=$(sh "$SRC/tests/live/run.sh" --dry-run "$@" "$T/live" 1002:7590 https://example.invalid/release); RC=$?; }
plan
t "both live actions default off" has "devd attach disabled"
t "rc defaults off" has "rc start disabled"
plan --attach pci0:1:0:0
t "live devd records the requested address" has "devd: attach_event pci0:1:0:0"
t "attach alone keeps rc off" has "rc start disabled"
plan --rc-start
t "live rc records service start" has "rc-start: /usr/local/etc/rc.d/strix_amdgpu start"
t "rc alone keeps attach off" has "devd attach disabled"
t "preview writes nothing" absent "$T/live"
echo "== results: $PASS passed, $FAILN failed"
[ "$FAILN" -eq 0 ]
