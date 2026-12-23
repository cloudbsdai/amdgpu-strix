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
hasnt() { ! has "$1"; }
rc() { [ "$RC" = "$1" ]; }
exists() { [ -e "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
same() { [ "$1" = "$2" ]; }
FW=boot/firmware/amdgpu
BASEENV="STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_KMOD=mock STRIX_PROVIDER_KLD=fake STRIX_PROVIDER_PANEL=mock STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$KFX/kernel-match.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console STRIX_KLD_LOG=$T/kld.log STRIX_KLD_STATE=$T/kld.state STRIX_SEQ_LOG=$T/seq.log STRIX_PROVIDER_FETCH=fakesrc FAKE_SRC=$T/fwsrc STRIX_PROVIDER_NET=fake STRIX_GPUFW=$SRC/tests/providers/gpufw.trace.sh STRIX_GPUFW_REAL=$STAGE/sbin/gpufw"
XENV=
mkdir -p "$T/fwsrc"; cp "$SERVER"/firmware/*.bin "$T/fwsrc/"
newroot() { N=$((N + 1)); ROOT=$T/r$N; mkdir -p "$ROOT"; XENV=; : > "$T/console"; : > "$T/seq.log"; rm -f "${T:?}/kld.log" "${T:?}/kld.state"; cp "$SERVER"/firmware/*.bin "$T/fwsrc/"; }
run() { OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT "$TOOL" "$@" 2>&1); RC=$?; }
installed() { newroot; run install; : > "$T/seq.log"; }
seqhas() { grep -qE -- "$1" "$T/seq.log"; }
seqnot() { ! seqhas "$1"; }
loads() { [ -f "$T/kld.log" ] && wc -l < "$T/kld.log" | tr -d ' ' || echo 0; }
# words: the sequence log reduced to what ran, in order: verify, fetch, load
words() { awk '/^gpufw /{ for (i = 2; i <= NF; i++) if ($i == "verify" || $i == "fetch") { printf "%s ", $i; break } } /^kldload/{ printf "load " } END { print "" }' "$T/seq.log" | sed 's/ $//'; }

# ---- the devd rule: a fake devd event drives the rule's own action ------------------------
RULE=$SRC/devd/strix-amdgpu.conf
rule_action() { sed -n 's/^[[:space:]]*action "\(.*\)";$/\1/p' "$RULE"; }
run_event() { # run_event EVENTFILE: expand the rule's action the way devd does, and run it
	vendor= device= class=
	while IFS='=' read -r _k _v; do case $_k in vendor) vendor=$_v ;; device) device=$_v ;; class) class=$_v ;; esac; done < "$1"
	_a=$(rule_action | sed -e "s|/usr/local/sbin/strix-amdgpu|$TOOL|" -e "s|\$vendor|$vendor|" -e "s|\$device|$device|" -e "s|\$class|$class|")
	OUT=$(env $BASEENV $XENV STRIX_ROOT=$ROOT sh -c "$_a" 2>&1); RC=$?
}
no_pci_address() { ! grep -Eq '(pci[0-9]+:[0-9]+:[0-9]+:[0-9]+|[0-9a-f]{2,4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]|@pci[0-9])' "$@"; }

echo "== devd rule: what it matches"
t "the rule matches vendor 0x1002" grep -q 'match "vendor" "0x1002"' "$RULE"
t "the rule matches the display class" grep -Eq 'match "class" "0x03' "$RULE"
t "the rule is a nomatch (a device with no driver)" grep -q '^nomatch' "$RULE"
t "no PCI address in the rule, the tools or the rc script" no_pci_address "$RULE" "$SRC/tools/strix-amdgpu" "$SRC/tools/gpufw" "$SRC/rc.d/strix_amdgpu"

echo "== devd rule: a device with a firmware set"
installed; rm "${ROOT:?}/$FW/gc_11_5_0_me.bin"
run_event "$FX/devd-event-strix.txt"
t "the event succeeds" rc 0
t "gpufw ran for the device the event named" seqhas '--id 1002:150e fetch --jsonl'
t "the missing file is back" exists "$ROOT/$FW/gc_11_5_0_me.bin"
t "the driver was loaded once" same "$(loads)" 1
t "the load came after the fetch" same "$(words | sed 's/ verify//g')" "fetch load"

echo "== devd rule: a device with no firmware set"
installed
run_event "$FX/devd-event-nosuchset.txt"
t "an ID with no set is refused (3)" rc 3
t "the refusal names the reason" has "no-set"
t "the refusal names the device" has "1002:ffff"
t "one refusal line, not a stream" same "$(printf '%s\n' "$OUT" | grep -c '1002:ffff')" 1
t "nothing was loaded" same "$(loads)" 0

echo "== results: $PASS passed, $FAILN failed"
[ "$FAILN" -eq 0 ]
