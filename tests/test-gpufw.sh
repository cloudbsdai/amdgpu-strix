#!/bin/sh
# test-gpufw.sh - gpufw: manifest validation, fetch, verify and atomic install, against fixture
# manifests and a fake fetcher. No network, no real firmware, no root; scratch under TMPDIR.
# SPDX-License-Identifier: BSD-2-Clause
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
command -v python3 >/dev/null 2>&1 || { echo "python3 missing: install it (make install-deps)"; exit 1; }
mkdir -p "${TMPDIR:-$root/tmp}"
W=$(mktemp -d "${TMPDIR:-$root/tmp}/gpufw.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
trap 'exit 130' HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { # check NAME COMMAND...
	n=$1; shift
	if "$@" >/dev/null 2>&1; then ok "$n"; else bad "$n"; fi
}
GPUFW="$root/tools/gpufw"
# what the line manifest of the amdgpu package says about itself; gpufw has no defaults for these
CONVERT_OPTS="--vendor amd --package strix-amdgpu --install-dir amdgpu"
PY="python3 -I -B"
FIX=$W/fix
$PY "$here/py/gpufw_fixture.py" "$FIX"
export FAKE_SRC=$FIX/src
FETCHER=$here/providers/gpufw-fetch.fake.sh
chmod +x "$FETCHER"
MAN=$FIX/manifest.json
$PY "$here/py/gpufw_edges.py" "$root/tools/gpufw.py" "$W" || fail=1
for format in json jsonl; do
	$PY "$here/py/gpufw_reasons.py" "$root" "$FIX" "$format" && ok "all-reasons-$format" || bad "all-reasons-$format"
done
strix_files=$(awk '($1 == "file" || $1 == "optional") && $2 == "strix" {n++} END {print n}' "$root/firmware/devices.manifest")
grep -Eq "per boot \([[:digit:]]+ of $strix_files\)" "$root/README.md" && ok readme-strix-count || bad readme-strix-count
gp() { # gp ROOTDIR args...: run gpufw against the fixture manifest and the fake fetcher
	r=$1; shift
	$GPUFW --manifest "$MAN" --root "$r" --fetcher "$FETCHER" "$@"
}
leftovers() { if find "$1" -name '.gpufw*' ! -name '.gpufw.lock' | grep -q .; then return 1; fi; return 0; }
leftovers_all() { [ -z "$(find "$1" -mindepth 1 ! -name .gpufw.lock 2>/dev/null)" ]; }
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
mkdir -p "$W/pristine"; cp "$FIX/src/"* "$W/pristine/"
restore() { rm -rf "$FIX/src"; mkdir -p "$FIX/src"; cp "$W/pristine/"* "$FIX/src/"; }
newroot() { rm -rf "$W/r"; mkdir "$W/r"; }
lines() { $PY "$here/py/gpufw_get.py" "$1"; }
reason() { # reason RESULT NAME: the "action reason" of NAME in a result file
	lines "$1" | awk -v n="$2" '$1==n { print $2 " " $3 }'
}
count_action() { lines "$1" | awk -v a="$2" '$2==a' | wc -l | tr -d ' '; }

# ---- the tool exists, says how to use it, and reports its version as numbers -------------
$GPUFW --help >"$W/help" 2>&1; rc=$?
[ $rc -eq 0 ] && ok help-exit || bad "help-exit $rc"
for w in fetch verify status list convert --manifest-version --json --jsonl --manifest --root --set --id --from --fetcher -n; do
	if grep -Eq -- "(^|[[:space:]])$w([[:space:],]|\$)" "$W/help"; then ok "help-names-$w"; else bad "help-names-$w"; fi
done
$GPUFW --version >"$W/ver" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -Eq '^gpufw [0-9]+\.[0-9]+\.[0-9]+$' "$W/ver"; then ok version-line; else bad "version-line $rc $(cat "$W/ver")"; fi
newroot
gp "$W/r" list --json >"$W/list.json" 2>/dev/null
$PY "$here/py/validate.py" "$root/schema/gpufw-result-1.schema.json" "$W/list.json" >/dev/null 2>&1 && ok list-json-valid-schema || bad "list-json-valid-schema"
[ "$($PY "$here/py/gpufw_get.py" "$W/list.json" tool.version.major 2>&1)" -ge 0 ] 2>/dev/null && ok version-integers || bad version-integers

# ---- usage errors are status 2 -----------------------------------------------------------
$GPUFW >/dev/null 2>&1; [ $? -eq 2 ] && ok usage-no-command || bad usage-no-command
$GPUFW frobnicate >/dev/null 2>&1; [ $? -eq 2 ] && ok usage-unknown-command || bad usage-unknown-command
gp "$W/r" fetch --bogus >/dev/null 2>&1; [ $? -eq 2 ] && ok usage-unknown-option || bad usage-unknown-option
gp "$W/r" fetch --set nosuch >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "nosuch" "$W/o"; then ok usage-unknown-set-named; else bad "usage-unknown-set-named $rc"; fi
gp "$W/r" fetch --id 1002:ffff >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "1002:ffff" "$W/o"; then ok usage-unknown-id-named; else bad "usage-unknown-id-named $rc"; fi
gp "$W/r" fetch --id nonsense >/dev/null 2>&1; [ $? -eq 2 ] && ok usage-malformed-id || bad usage-malformed-id
gp "$W/r" fetch --set strix --id 1002:150e >/dev/null 2>&1; [ $? -eq 2 ] && ok usage-set-and-id-together || bad usage-set-and-id-together

# ---- a fetch places, verifies and installs ----------------------------------------------
newroot
gp "$W/r" fetch --set strix --json >"$W/f.json" 2>"$W/f.err"; rc=$?
[ $rc -eq 0 ] && ok fetch-exit-0 || bad "fetch-exit-0 $rc $(cat "$W/f.err")"
D=$W/r/amdgpu
for n in gc_a.bin gc_b.bin opt_c.bin; do
	if [ -f "$D/$n" ] && [ "$(sha "$D/$n")" = "$(sha "$FIX/src/$n")" ]; then ok "fetch-placed-$n"; else bad "fetch-placed-$n"; fi
done
[ ! -e "$D/other_d.bin" ] && ok fetch-set-only-its-files || bad fetch-set-only-its-files
check fetch-no-temp-leftovers leftovers "$W/r"
$PY "$here/py/validate.py" "$root/schema/gpufw-result-1.schema.json" "$W/f.json" >/dev/null 2>&1 && ok fetch-json-valid-schema || bad fetch-json-valid-schema
[ "$(count_action "$W/f.json" placed)" = 3 ] && ok fetch-json-three-placed || bad fetch-json-three-placed
$PY "$here/py/validate.py" "$root/schema/gpufw-manifest-1.schema.json" "$MAN" >/dev/null 2>&1 && ok fixture-manifest-valid-schema || bad fixture-manifest-valid-schema
if stat -c %a "$D/gc_a.bin" >/dev/null 2>&1; then mode=$(stat -c %a "$D/gc_a.bin"); else mode=$(stat -f %Lp "$D/gc_a.bin"); fi
[ "$mode" = 444 ] && ok fetch-file-mode-0444 || bad "fetch-file-mode-0444 $mode"

# ---- a rerun changes nothing -------------------------------------------------------------
before=$(ls -li "$D" | sort)
gp "$W/r" fetch --set strix --json >"$W/f2.json" 2>/dev/null; rc=$?
after=$(ls -li "$D" | sort)
[ $rc -eq 0 ] && ok rerun-exit-0 || bad "rerun-exit-0 $rc"
[ "$before" = "$after" ] && ok rerun-files-untouched || bad rerun-files-untouched
[ "$(count_action "$W/f2.json" present)" = 3 ] && ok rerun-all-present || bad rerun-all-present
( FAKE_NET_DOWN=1; export FAKE_NET_DOWN; gp "$W/r" fetch --set strix >/dev/null 2>&1 ); [ $? -eq 0 ] && ok rerun-needs-no-network || bad rerun-needs-no-network

# ---- verify and status -------------------------------------------------------------------
gp "$W/r" verify --set strix --json >"$W/v.json" 2>/dev/null; rc=$?
[ $rc -eq 0 ] && ok verify-good-exit-0 || bad "verify-good-exit-0 $rc"
chmod u+w "$D/gc_a.bin"; printf 'tampered' >> "$D/gc_a.bin"
gp "$W/r" verify --set strix --json >"$W/v.json" 2>/dev/null; rc=$?
[ $rc -eq 1 ] && ok verify-corrupt-exit-1 || bad "verify-corrupt-exit-1 $rc"
[ "$(reason "$W/v.json" gc_a.bin)" = "bad bad-sha256" ] && ok verify-corrupt-named || bad "verify-corrupt-named: $(reason "$W/v.json" gc_a.bin)"
gp "$W/r" fetch --set strix --json >"$W/f3.json" 2>/dev/null; rc=$?
if [ $rc -eq 0 ] && [ "$(sha "$D/gc_a.bin")" = "$(sha "$FIX/src/gc_a.bin")" ]; then ok fetch-repairs-corrupt-file; else bad "fetch-repairs-corrupt-file $rc"; fi
[ "$(reason "$W/f3.json" gc_a.bin)" = "replaced -" ] && ok fetch-repair-says-replaced || bad "fetch-repair-says-replaced: $(reason "$W/f3.json" gc_a.bin)"
rm -f "$D/gc_b.bin"
gp "$W/r" verify --set strix --json >"$W/v.json" 2>/dev/null; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/v.json" gc_b.bin)" = "missing missing" ]; then ok verify-missing-named; else bad "verify-missing-named $rc"; fi
gp "$W/r" fetch --set strix >/dev/null 2>&1
gp "$W/r" status --set strix >"$W/s.txt" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q "files installed" "$W/s.txt"; then ok status-says-how-many-installed; else bad "status-says-how-many-installed $rc"; fi
gp "$W/r2" verify --set strix >/dev/null 2>&1; [ $? -eq 1 ] && ok verify-nothing-installed-exit-1 || bad verify-nothing-installed-exit-1

# ---- dry run and device resolution ---------------------------------------------------------
newroot
gp "$W/r" fetch --id 1002:150e -n --json >"$W/n.json" 2>/dev/null; rc=$?
[ $rc -eq 0 ] && ok dryrun-id-exit-0 || bad "dryrun-id-exit-0 $rc"
[ ! -e "$W/r/amdgpu" ] && ok dryrun-changes-nothing || bad dryrun-changes-nothing
[ "$(count_action "$W/n.json" would-place)" = 3 ] && ok dryrun-resolves-strix-set || bad dryrun-resolves-strix-set
[ "$($PY "$here/py/gpufw_get.py" "$W/n.json" dry_run)" = true ] && ok dryrun-flag-in-json || bad dryrun-flag-in-json
gp "$W/r" fetch --id 1002:7480 >/dev/null 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -f "$W/r/amdgpu/other_d.bin" ] && [ ! -e "$W/r/amdgpu/gc_a.bin" ]; then ok id-resolves-other-set; else bad "id-resolves-other-set $rc"; fi
newroot; gp "$W/r" fetch >/dev/null 2>&1
if [ -f "$W/r/amdgpu/gc_a.bin" ] && [ -f "$W/r/amdgpu/other_d.bin" ]; then ok no-selector-means-every-set; else bad no-selector-means-every-set; fi

# ---- jsonl --------------------------------------------------------------------------------
newroot
gp "$W/r" fetch --set strix --jsonl >"$W/e.jsonl" 2>&1; rc=$?
nl=$(wc -l < "$W/e.jsonl" | tr -d ' ')
[ $rc -eq 0 ] && [ "$nl" = 4 ] && ok jsonl-one-line-per-file-plus-summary || bad "jsonl-lines $rc $nl"
allv=1
while IFS= read -r line; do
	printf '%s\n' "$line" > "$W/line.json"
	$PY "$here/py/validate.py" "$root/schema/gpufw-event-1.schema.json" "$W/line.json" >/dev/null 2>&1 || allv=0
done < "$W/e.jsonl"
$PY "$here/py/gpufw_events.py" "$W/e.jsonl" >/dev/null 2>&1 || allv=0
[ $allv -eq 1 ] && ok jsonl-every-line-valid-schema || bad jsonl-every-line-valid-schema
printf '{"schema": 1, "event": "file"}\n' > "$W/thin.jsonl"
if $PY "$here/py/gpufw_events.py" "$W/thin.jsonl" >/dev/null 2>&1; then bad jsonl-checker-refuses-thin-file-event; else ok jsonl-checker-refuses-thin-file-event; fi
printf '{"schema": 1, "event": "summary", "tool": {}, "command": "fetch", "ok": true, "exit": 0, "counts": {}}\n' > "$W/thin.jsonl"
if $PY "$here/py/gpufw_events.py" "$W/thin.jsonl" >/dev/null 2>&1; then bad jsonl-checker-refuses-thin-summary; else ok jsonl-checker-refuses-thin-summary; fi
tail -1 "$W/e.jsonl" | grep -q '"event": *"summary"' && ok jsonl-ends-with-summary || bad jsonl-ends-with-summary
gp "$W/r" fetch --json --jsonl >/dev/null 2>&1; [ $? -eq 2 ] && ok json-and-jsonl-together-refused || bad json-and-jsonl-together-refused

# ---- refusals, each with a named reason ---------------------------------------------------
# bad hash: same size, other content
restore; newroot
sz=$(wc -c < "$FIX/src/gc_a.bin" | tr -d ' ')
head -c "$sz" /dev/zero | tr '\0' 'Z' > "$FIX/src/gc_a.bin"
gp "$W/r" fetch --set strix --json >"$W/b.json" 2>"$W/b.err"; rc=$?
[ $rc -eq 1 ] && ok badhash-exit-1 || bad "badhash-exit-1 $rc"
[ "$(reason "$W/b.json" gc_a.bin)" = "failed bad-sha256" ] && ok badhash-named || bad "badhash-named: $(reason "$W/b.json" gc_a.bin)"
[ ! -e "$W/r/amdgpu/gc_a.bin" ] && ok badhash-not-installed || bad badhash-not-installed
check badhash-no-temp-leftovers leftovers "$W/r"
[ -f "$W/r/amdgpu/gc_b.bin" ] && ok badhash-other-files-still-placed || bad badhash-other-files-still-placed
if grep -q 'gc_a.bin' "$W/b.err" && grep -q 'bad-sha256' "$W/b.err"; then ok badhash-error-on-stderr; else bad badhash-error-on-stderr; fi
# a bad refresh leaves the installed file as it was
restore; newroot; gp "$W/r" fetch --set strix >/dev/null 2>&1
head -c "$sz" /dev/zero | tr '\0' 'Z' > "$FIX/src/gc_a.bin"
chmod u+w "$W/r/amdgpu/gc_a.bin"; printf 'x' >> "$W/r/amdgpu/gc_a.bin"; kept=$(sha "$W/r/amdgpu/gc_a.bin")
gp "$W/r" fetch --set strix >/dev/null 2>&1
[ "$(sha "$W/r/amdgpu/gc_a.bin")" = "$kept" ] && ok badhash-refresh-leaves-old-file || bad badhash-refresh-leaves-old-file
# truncated download
restore; newroot
head -c 100 "$W/pristine/gc_b.bin" > "$FIX/src/gc_b.bin"
gp "$W/r" fetch --set strix --json >"$W/t.json" 2>/dev/null; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/t.json" gc_b.bin)" = "failed truncated" ]; then ok truncated-refused-named; else bad "truncated-refused-named $rc $(reason "$W/t.json" gc_b.bin)"; fi
[ ! -e "$W/r/amdgpu/gc_b.bin" ] && ok truncated-not-installed || bad truncated-not-installed
check truncated-no-temp-leftovers leftovers "$W/r"
# longer than the pinned size
restore; newroot
cat "$W/pristine/gc_b.bin" "$W/pristine/gc_b.bin" > "$FIX/src/gc_b.bin"
gp "$W/r" fetch --set strix --json >"$W/t.json" 2>/dev/null; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/t.json" gc_b.bin)" = "failed oversize" ]; then ok oversize-refused-named; else bad "oversize-refused-named $rc $(reason "$W/t.json" gc_b.bin)"; fi
check oversize-no-temp-leftovers leftovers "$W/r"
# a required file the source does not have
restore; newroot; rm -f "$FIX/src/gc_b.bin"
gp "$W/r" fetch --set strix --json >"$W/m.json" 2>/dev/null; rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/m.json" gc_b.bin)" = "failed source-missing" ]; then ok missing-required-exit-3-named; else bad "missing-required-exit-3-named $rc $(reason "$W/m.json" gc_b.bin)"; fi
[ -f "$W/r/amdgpu/gc_a.bin" ] && ok missing-other-files-still-placed || bad missing-other-files-still-placed
# an optional file the source does not have is skipped
restore; newroot; rm -f "$FIX/src/opt_c.bin"
gp "$W/r" fetch --set strix --json >"$W/m.json" 2>/dev/null; rc=$?
if [ $rc -eq 0 ] && [ "$(reason "$W/m.json" opt_c.bin)" = "skipped-optional optional-absent" ]; then ok missing-optional-skipped; else bad "missing-optional-skipped $rc $(reason "$W/m.json" opt_c.bin)"; fi
newroot
mkdir "$W/shim"
cp "$root/tools/lib/"*.sh "$W/shim/"
chmod +x "$W/shim/gpufw-fetch.sh"
STRIX_TEST_HARNESS=1 STRIX_ROOT="$W/r" STRIX_PROVIDER_PATH="$here/providers" STRIX_PROVIDER_FETCH=fakesrc \
	$GPUFW --manifest "$MAN" --root "$W/r" --fetcher "$W/shim/gpufw-fetch.sh" fetch --set strix --json >"$W/m.json" 2>"$W/err"; rc=$?
if [ $rc -eq 0 ] && [ -f "$W/r/amdgpu/gc_a.bin" ] && [ "$(reason "$W/m.json" opt_c.bin)" = "skipped-optional optional-absent" ]; then ok shim-optional; else bad "shim-optional $rc"; fi
# network failure
restore; newroot
( FAKE_NET_DOWN=1; export FAKE_NET_DOWN; gp "$W/r" fetch --set strix --json >"$W/net.json" 2>"$W/net.err" ); rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/net.json" gc_a.bin)" = "failed fetch-failed" ]; then ok network-failure-exit-3-named; else bad "network-failure-exit-3-named $rc $(reason "$W/net.json" gc_a.bin)"; fi
[ ! -e "$W/r/amdgpu/gc_a.bin" ] && ok network-failure-nothing-installed || bad network-failure-nothing-installed
check network-failure-no-temp-leftovers leftovers "$W/r"
[ "$(reason "$W/net.json" opt_c.bin)" = "failed fetch-failed" ] && grep -q '"tried": false' "$W/net.json" && ok network-failure-later-files-not-tried || bad network-failure-later-files-not-tried
newroot; gp "$W/r" fetch --set strix --fetcher "$W/no-such-fetcher" >"$W/o" 2>&1; rc=$?
[ $rc -eq 3 ] && ok missing-fetcher-exit-3 || bad "missing-fetcher-exit-3 $rc"

# ---- --from DIR --------------------------------------------------------------------------
restore; newroot
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/pristine" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && [ -f "$W/r/amdgpu/gc_a.bin" ] && ok from-dir-places || bad "from-dir-places $rc"
newroot; mkdir "$W/part"; cp "$W/pristine/gc_a.bin" "$W/part/"
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/part" --json >"$W/p.json" 2>/dev/null; rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/p.json" gc_b.bin)" = "failed source-missing" ]; then ok from-dir-missing-named; else bad "from-dir-missing-named $rc"; fi
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/nodir" >/dev/null 2>&1; [ $? -eq 3 ] && ok from-dir-absent-exit-3 || bad from-dir-absent-exit-3

# ---- bad manifests are refused before anything is touched --------------------------------
$PY "$here/py/gpufw_mutate.py" "$MAN" "$W/shared.json" shared
check shared-pin $GPUFW --manifest "$W/shared.json" --root "$W/r" list
for cf in ambiguous:"multiple sets" conflict:"conflicting hashes" notjson:"not JSON" schema2:"reads schema" slash:"plain file name" dotdot:"plain file name" http:"https://" shortsha:"64 lower case hex" dupname:"appears twice" nosize:"positive integer" negsize:"positive integer" strver:"version must be" baddevice:"nosuchset" baddir:"one plain directory name"; do
	c=${cf%%:*}; frag=${cf#*:}
	$PY "$here/py/gpufw_mutate.py" "$MAN" "$W/m-$c.json" $c
	newroot
	$GPUFW --manifest "$W/m-$c.json" --root "$W/r" --fetcher "$FETCHER" fetch --json >"$W/bm.json" 2>"$W/bm.err"; rc=$?
	if [ $rc -eq 1 ] && grep -q 'bad-manifest' "$W/bm.err" && grep -q -- "$frag" "$W/bm.err"; then ok "manifest-$c-refused"; else bad "manifest-$c-refused $rc $(head -c 200 "$W/bm.err")"; fi
	[ -z "$(ls -A "$W/r")" ] && ok "manifest-$c-touches-nothing" || bad "manifest-$c-touches-nothing"
done
$GPUFW --manifest "$W/nonexistent.json" --root "$W/r" fetch >"$W/o" 2>&1; rc=$?
[ $rc -eq 3 ] && ok manifest-absent-exit-3 || bad "manifest-absent-exit-3 $rc"

# ---- another run holds the lock: waited for, bounded, then said plainly (in tests/py/gpufw_limits_unit.py) ------------
# ---- convert: the line manifest of this repo becomes a gpufw manifest -----------------------
$GPUFW convert $CONVERT_OPTS "$root/firmware/devices.manifest" --manifest-version 2026.12.1 >"$W/conv.json" 2>"$W/conv.err"; rc=$?
[ $rc -eq 0 ] && ok convert-exit-0 || bad "convert-exit-0 $rc $(cat "$W/conv.err")"
$PY "$here/py/validate.py" "$root/schema/gpufw-manifest-1.schema.json" "$W/conv.json" >/dev/null 2>&1 && ok convert-valid-schema || bad convert-valid-schema
want=$(awk '($1=="file" || $1=="optional") && $2=="strix" { print $3, $4, $5 }' "$root/firmware/devices.manifest" | sort)
got=$($PY -c '
import json, sys
m = json.load(open(sys.argv[1]))
for s in m["sets"]:
    if s["name"] == "strix":
        for f in s["files"]: print(f["name"], f["size"], f["sha256"])
' "$W/conv.json" | sort)
[ -n "$want" ] && [ "$want" = "$got" ] && ok convert-hashes-equal-source-lines || bad convert-hashes-equal-source-lines
grep -q '"1002:150e"' "$W/conv.json" && ok convert-maps-strix-id || bad convert-maps-strix-id
rev=$(awk '$1=="revision" { print $2; exit }' "$root/firmware/devices.manifest")
grep -q "$rev/amdgpu/gc_11_5_0_pfp.bin" "$W/conv.json" && ok convert-url-pinned-to-revision || bad convert-url-pinned-to-revision
[ "$($PY "$here/py/gpufw_get.py" "$W/conv.json" version.minor 2>/dev/null)" = "12" ] && ok convert-version-integers || bad convert-version-integers
for directive in file optional; do
	cp "$root/firmware/devices.manifest" "$W/short"
	echo "$directive strix missing.bin 123" >> "$W/short"
	$GPUFW convert $CONVERT_OPTS "$W/short" >"$W/out" 2>"$W/err"; rc=$?
	if [ "$rc" = 1 ] && grep -q bad-manifest "$W/err" && [ ! -s "$W/out" ]; then ok "short-$directive"; else bad "short-$directive"; fi
done
$GPUFW convert $CONVERT_OPTS "$W/nonexistent" >/dev/null 2>&1; [ $? -eq 3 ] && ok convert-absent-input-exit-3 || bad convert-absent-input-exit-3
# the shipped manifest is the conversion of the line manifest: nothing typed by hand
if [ -f "$root/firmware/gpufw-manifest.json" ]; then
	sv=$($PY "$here/py/gpufw_get.py" "$root/firmware/gpufw-manifest.json" version.string)
	$GPUFW convert $CONVERT_OPTS "$root/firmware/devices.manifest" --manifest-version "$sv" >"$W/conv2.json" 2>&1
	cmp -s "$W/conv2.json" "$root/firmware/gpufw-manifest.json" && ok shipped-manifest-is-the-conversion || bad shipped-manifest-is-the-conversion
	$PY "$here/py/validate.py" "$root/schema/gpufw-manifest-1.schema.json" "$root/firmware/gpufw-manifest.json" >/dev/null 2>&1 && ok shipped-manifest-valid-schema || bad shipped-manifest-valid-schema
else
	bad shipped-manifest-present
fi
# the dry run for the Strix ID resolves the real set, offline
newroot
$GPUFW --manifest "$root/firmware/gpufw-manifest.json" --root "$W/r" fetch --id 1002:150e -n --json >"$W/real.json" 2>/dev/null; rc=$?
wp=$(count_action "$W/real.json" would-place)
wantn=$(awk '($1=="file" || $1=="optional") && $2=="strix"' "$root/firmware/devices.manifest" | wc -l | tr -d ' ')
[ $rc -eq 0 ] && [ "$wantn" -gt 0 ] && [ "$wp" = "$wantn" ] && ok real-manifest-dryrun-resolves-strix || bad "real-manifest-dryrun-resolves-strix $rc $wp of $wantn"

# ---- the version flag only prints; a missing manifest names itself; usage errors point at help ----
newroot
gp "$W/r" fetch --set strix --version >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -Eq '^gpufw [0-9]' "$W/o" && [ ! -e "$W/r/amdgpu" ]; then ok version-flag-with-command-only-prints; else bad "version-flag-with-command-only-prints $rc"; fi
$GPUFW --version fetch >"$W/o" 2>&1; rc=$?
[ $rc -eq 0 ] && grep -Eq '^gpufw [0-9]' "$W/o" && ok version-flag-first-prints || bad "version-flag-first-prints $rc"
$GPUFW --manifest "$W/nonexistent.json" list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 3 ] && grep -q 'no-manifest' "$W/o" && grep -q -- '--manifest FILE' "$W/o"; then ok no-manifest-named-with-hint; else bad "no-manifest-named-with-hint $rc"; fi
gp "$W/r" fetch --frm x >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q -- '--help' "$W/o"; then ok usage-error-points-at-help; else bad "usage-error-points-at-help $rc"; fi
gp "$W/r" fetch --manifest-version 1.0 >/dev/null 2>&1; [ $? -eq 2 ] && ok manifest-version-only-with-convert || bad manifest-version-only-with-convert

# ---- list and status speak to people ---------------------------------------------------------
newroot
gp "$W/r" list --set strix >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && head -1 "$W/o" | grep -q 'SET.*FILE.*SIZE' && grep -q '0 of 3 files installed' "$W/o" && ! grep -qi failed "$W/o"; then ok list-text-header-and-count; else bad "list-text-header-and-count $rc"; fi
gp "$W/r" status --set strix >"$W/o" 2>&1; rc=$?
if [ $rc -eq 1 ] && grep -q 'next: run' "$W/o" && grep -q 'not installed' "$W/o"; then ok status-says-next-step; else bad "status-says-next-step $rc"; fi
gp "$W/r" fetch --set strix >/dev/null 2>&1
gp "$W/r" status --set strix >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q 'nothing to do' "$W/o"; then ok status-clean-says-nothing-to-do; else bad "status-clean-says-nothing-to-do $rc"; fi
rm -f "$W/r/amdgpu/gc_b.bin"; chmod u+w "$W/r/amdgpu/gc_a.bin"; printf 'x' >> "$W/r/amdgpu/gc_a.bin"
gp "$W/r" list --set strix --json >"$W/l.json" 2>/dev/null; gp "$W/r" verify --set strix --json >"$W/v.json" 2>/dev/null
[ "$(lines "$W/l.json")" = "$(lines "$W/v.json")" ] && ok list-and-verify-agree-per-file || bad list-and-verify-agree-per-file
# a failure prints once in words, not twice
newroot
( FAKE_NET_DOWN=1; export FAKE_NET_DOWN; gp "$W/r" fetch --set strix >"$W/o" 2>"$W/e" )
[ "$(grep -c 'failed: gc_a.bin (fetch-failed)' "$W/o")" = 1 ] && [ -z "$(grep -v 'fetch stopped' "$W/e")" ] && ok text-failure-printed-once || bad text-failure-printed-once

# a link in a --from directory is not followed: it answers as a file that is not there, whatever it points at
newroot; rm -rf "$W/lk"; mkdir "$W/lk"; ln -s /etc/passwd "$W/lk/gc_a.bin"
$GPUFW --manifest "$MAN" --root "$W/r" --from "$W/lk" fetch --set strix --json >"$W/lk.out" 2>/dev/null
[ "$(reason "$W/lk.out" gc_a.bin)" = "failed source-missing" ] && ! grep -qE '"reason": "(truncated|oversize|bad-sha256)"' "$W/lk.out" && ok from-dir-link-is-source-missing || bad "from-dir-link-is-source-missing $(tr -d "\n " < "$W/lk.out" | head -c 400)"

# ---- the default fetcher tells a 404 from a failure --------------------------------------------
LIMITS=$W/limits.out
$PY "$here/py/gpufw_limits_unit.py" "$root/tools/gpufw.py" "$MAN" "$FIX/src" >"$LIMITS" 2>&1; rc=$?
[ $rc -eq 0 ] && ok limits-unit-passes || bad "limits-unit-passes $(grep '^FAIL' "$LIMITS" | head -3)"
for n in "the fetch program is the absolute one, not the one on PATH" "a 404 from fetch(1) is source-missing" "a refused connection is fetch-failed" \
	"a transfer failure stops the fetch: the fetcher ran once" "the total time limit stops the fetch after the file in progress" \
	"a held lock ends with the locked status" "a lock released within the wait lets the fetch go on" "the message says another run holds the lock"; do
	grep -q "^ok   $n" "$LIMITS" && ok "limit: $n" || bad "limit: $n"
done
grep -q "^ok   a held lock ends with the locked status" "$LIMITS" && ok lock-held-exit-4 || bad lock-held-exit-4
grep -q "^ok   a 404 from fetch(1) is source-missing" "$LIMITS" && ok default-fetcher-404-is-source-missing || bad default-fetcher-404-is-source-missing
grep -q "^ok   a refused connection is fetch-failed" "$LIMITS" && ok default-fetcher-refused-is-fetch-failed || bad default-fetcher-refused-is-fetch-failed

# ---- files the caller cannot write or read are named failures, not tracebacks -----------------------
if [ "$(id -u)" -eq 0 ]; then
	ok "unwritable-dir-write-failed (skipped: root writes anywhere)"
	ok "unreadable-file-named (skipped: root reads anything)"
else
	restore; newroot; mkdir -p "$W/r/amdgpu"; : > "$W/r/amdgpu/.gpufw.lock"; chmod 555 "$W/r/amdgpu"
	gp "$W/r" fetch --set strix --json >"$W/ro.json" 2>"$W/ro.err"; rc=$?
	chmod 755 "$W/r/amdgpu"
	if [ $rc -eq 1 ] && [ "$(reason "$W/ro.json" gc_a.bin)" = "failed write-failed" ] && ! grep -q Traceback "$W/ro.err"; then ok unwritable-dir-write-failed; else bad "unwritable-dir-write-failed $rc"; fi
	newroot; gp "$W/r" fetch --set strix >/dev/null 2>&1; chmod 000 "$W/r/amdgpu/gc_a.bin"
	gp "$W/r" verify --set strix --json >"$W/un.json" 2>"$W/un.err"; rc=$?
	chmod 644 "$W/r/amdgpu/gc_a.bin"
	if [ $rc -eq 1 ] && [ "$(reason "$W/un.json" gc_a.bin)" = "bad bad-sha256" ] && ! grep -q Traceback "$W/un.err"; then ok unreadable-file-named; else bad "unreadable-file-named $rc $(reason "$W/un.json" gc_a.bin)"; fi
fi
# status --jsonl carries one line per file like verify
newroot; gp "$W/r" status --set strix --jsonl >"$W/st.jsonl" 2>/dev/null
[ "$(wc -l < "$W/st.jsonl" | tr -d ' ')" = 4 ] && ok status-jsonl-per-file-lines || bad status-jsonl-per-file-lines
# convert takes its options before or after the file; the manifest version must be three numbers
$GPUFW convert $CONVERT_OPTS --manifest-version 2026.12.1 "$root/firmware/devices.manifest" >"$W/o" 2>&1; rc=$?
[ $rc -eq 0 ] && ok convert-options-before-file || bad "convert-options-before-file $rc"
$GPUFW convert $CONVERT_OPTS "$root/firmware/devices.manifest" --manifest-version "1.2.3
" >/dev/null 2>&1; [ $? -eq 2 ] && ok convert-manifest-version-no-trailing-newline || bad convert-manifest-version-no-trailing-newline
$GPUFW convert $CONVERT_OPTS "$root/firmware/devices.manifest" --manifest-version one.two >/dev/null 2>&1; [ $? -eq 2 ] && ok convert-manifest-version-validated || bad convert-manifest-version-validated
printf 'manifest 1\nrevision abc\nfwsource url https://x/@COMMIT@/@NAME@\nfile s a.bin lots 00\n' > "$W/badsize.manifest"
$GPUFW convert $CONVERT_OPTS "$W/badsize.manifest" >"$W/o" 2>&1; rc=$?
[ $rc -eq 1 ] && grep -q 'bad-manifest' "$W/o" && ok convert-bad-size-named || bad "convert-bad-size-named $rc"

# ---- run for another user (doas): the caller cannot steer a root run ---------------------------------
$PY "$here/py/gpufw_delegated.py" "$root/tools/gpufw.py" "$W" >"$W/o" 2>&1; rc=$?
[ $rc -eq 0 ] && ok delegated-root-refuses-caller-options || bad "delegated-root-refuses-caller-options: $(cat "$W/o")"

# ---- the captured samples are what the tool prints, and they validate -------------------------------
SM=$root/tests/fixtures/gpufw-manifest.sample.json
cmp -s "$SM" "$MAN" && ok sample-manifest-is-the-fixture || bad sample-manifest-is-the-fixture
# the captured failure run: gc_b.bin truncated, opt_c.bin absent from the source; the root is normalised
restore; newroot
head -c 100 "$W/pristine/gc_b.bin" > "$FIX/src/gc_b.bin"; rm -f "$FIX/src/opt_c.bin"
gp "$W/r" fetch --set strix --json 2>/dev/null | sed "s|$W/r|/boot/firmware|" >"$W/live.json"
cmp -s "$W/live.json" "$root/tests/fixtures/gpufw-result.sample.json" && ok sample-result-is-live-output || bad sample-result-is-live-output
newroot
gp "$W/r" fetch --set strix --jsonl 2>/dev/null | sed "s|$W/r|/boot/firmware|" >"$W/live.jsonl"
cmp -s "$W/live.jsonl" "$root/tests/fixtures/gpufw-events.sample.jsonl" && ok sample-events-are-live-output || bad sample-events-are-live-output
restore
$PY "$here/py/validate.py" "$root/schema/gpufw-result-1.schema.json" "$root/tests/fixtures/gpufw-result.sample.json" >/dev/null 2>&1 && ok sample-result-valid-schema || bad sample-result-valid-schema
$PY "$here/py/gpufw_events.py" "$root/tests/fixtures/gpufw-events.sample.jsonl" >/dev/null 2>&1 && ok sample-events-valid-rules || bad sample-events-valid-rules
for s in manifest result event; do
	grep -q "gpufw-$s-1.schema.json" "$root/schema/samples.json" && ok "samples-json-names-$s-schema" || bad "samples-json-names-$s-schema"
done

# ---- docs ------------------------------------------------------------------------------
check man-page-lints-clean mandoc -T lint "$root/man/gpufw.8"
grep -q 'gpufw' "$root/README.md" && ok readme-describes-gpufw || bad readme-describes-gpufw
for w in "--json" "--jsonl" "bad-sha256" "truncated" "oversize" "source-missing" "fetch-failed" "write-failed" "bad-manifest" "no-manifest" "optional-absent" "missing" "EXIT STATUS"; do
	grep -q -- "$w" "$root/man/gpufw.8" && ok "man-documents-$w" || bad "man-documents-$w"
done
for s in manifest result event; do
	$PY -c 'import json,sys; json.load(open(sys.argv[1]))' "$root/schema/gpufw-$s-1.schema.json" >/dev/null 2>&1 && ok "schema-$s-is-json" || bad "schema-$s-is-json"
done

# ---- merge-review hold: an oversize download, a generic convert, a manifest beside the tool, an unsearchable directory ----
# a source far larger than its pin, through the real fetch(1): oversize, and nothing is left in the directory
if command -v fetch >/dev/null 2>&1; then
	rm -rf "$W/big"; mkdir -p "$W/big"
	$PY "$here/py/gpufw_bigsource.py" "$W/big"
	$GPUFW --manifest "$W/big/m.json" --root "$W/big/r" fetch --json >"$W/big/o.json" 2>/dev/null; rc=$?
	if [ $rc -eq 1 ] && [ "$(reason "$W/big/o.json" a.bin)" = "failed oversize" ]; then ok real-fetch-oversize-named-oversize; else bad "real-fetch-oversize-named-oversize $rc $(reason "$W/big/o.json" a.bin)"; fi
	check real-fetch-oversize-leaves-nothing leftovers_all "$W/big/r/amdgpu"
else
	ok "real-fetch-oversize-named-oversize (skipped: no fetch(1))"; ok "real-fetch-oversize-leaves-nothing (skipped: no fetch(1))"
fi
# convert is generic: the vendor, the package and the install directory are options
$GPUFW convert --vendor nvidia --package nv-pkg --install-dir nvidia "$root/firmware/devices.manifest" >"$W/cv.json" 2>"$W/cv.err"; rc=$?
if [ $rc -eq 0 ] && [ "$($PY "$here/py/gpufw_get.py" "$W/cv.json" vendor 2>/dev/null)" = nvidia ] && [ "$($PY "$here/py/gpufw_get.py" "$W/cv.json" install_dir 2>/dev/null)" = nvidia ] && [ "$($PY "$here/py/gpufw_get.py" "$W/cv.json" package 2>/dev/null)" = nv-pkg ]; then ok convert-vendor-package-install-dir-options; else bad "convert-vendor-package-install-dir-options $rc"; fi
$GPUFW convert --install-dir ../x "$root/firmware/devices.manifest" >/dev/null 2>&1; [ $? -ne 0 ] && ok convert-install-dir-refuses-a-path || bad convert-install-dir-refuses-a-path
$GPUFW convert --vendor "" "$root/firmware/devices.manifest" >/dev/null 2>&1; [ $? -eq 2 ] && ok convert-empty-vendor-is-usage || bad convert-empty-vendor-is-usage
$GPUFW convert "$root/firmware/devices.manifest" >"$W/cv0.json" 2>"$W/cv0.err"; rc=$?
if [ $rc -eq 2 ] && grep -q -- "--vendor" "$W/cv0.err" && [ ! -s "$W/cv0.json" ]; then ok convert-needs-its-vendor-package-and-install-dir; else bad "convert-needs-its-vendor-package-and-install-dir $rc"; fi
# one manifest per provider: <prefix>/share/gpufw/manifests/<provider>.json, found beside the tool by the path it
# was run as (a link is not resolved), the fixed installed directory in a checkout
rm -rf "$W/pfx"
mkdir -p "$W/pfx/sbin" "$W/pfx/share/gpufw/manifests"
mkdir -p "$W/pfx/libexec"
cp -R "$root/tools/gpufwlib" "$root/tools/gpufw.py" "$root/tools/lib/python.sh" "$W/pfx/libexec/"
cp "$root/tools/gpufw" "$W/pfx/sbin/gpufw"
cp "$MAN" "$W/pfx/share/gpufw/manifests/fixture.json"
env -u GPUFW_MANIFEST "$W/pfx/sbin/gpufw" --root "$W/pfx/r" list >"$W/pfx/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q gc_a.bin "$W/pfx/o"; then ok default-manifest-is-beside-the-tool; else bad "default-manifest-is-beside-the-tool $rc"; fi
rm -rf "$W/lnk"; mkdir -p "$W/lnk/sbin" "$W/lnk/share/gpufw/manifests"; ln -s "$W/pfx/sbin/gpufw" "$W/lnk/sbin/gpufw"; cp "$MAN" "$W/lnk/share/gpufw/manifests/fixture.json"
printf 'not a manifest' > "$W/pfx/share/gpufw/manifests/fixture.json"
env -u GPUFW_MANIFEST "$W/lnk/sbin/gpufw" --root "$W/lnk/r" list >"$W/lnk/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q gc_a.bin "$W/lnk/o"; then ok default-manifest-follows-the-path-run-by; else bad "default-manifest-follows-the-path-run-by $rc"; fi
rm -rf "$W/co"
mkdir -p "$W/co/lib"
cp "$root/tools/lib/python.sh" "$W/co/lib/"
cp -R "$root/tools/gpufwlib" "$root/tools/gpufw.py" "$W/co/"
cp "$root/tools/gpufw" "$W/co/gpufw"
if [ -d /usr/local/share/gpufw/manifests ]; then ok "checkout-uses-the-fixed-directory (skipped: this host has one)"; else
	env -u GPUFW_MANIFEST "$W/co/gpufw" list >"$W/co/o" 2>&1; rc=$?
	if [ $rc -eq 3 ] && grep -q "/usr/local/share/gpufw/manifests" "$W/co/o"; then ok checkout-uses-the-fixed-directory; else bad "checkout-uses-the-fixed-directory $rc"; fi
fi
# several providers: a device, a provider name or --manifest chooses; nothing to choose by is a usage error
rm -rf "$W/prov"; mkdir -p "$W/prov"; cp "$MAN" "$W/prov/alpha.json"
$PY -I -B -c '
import json, sys
m = json.load(open(sys.argv[1]))
m["package"] = "beta-pkg"; m["install_dir"] = "betafw"
m["devices"] = [{"id": "8086:0001", "name": "Beta", "set": "other"}]
json.dump(m, open(sys.argv[2], "w"))' "$MAN" "$W/prov/beta.json"
gp2() { $GPUFW --manifests "$W/prov" --root "$W/r" "$@"; }
newroot
gp2 --id 1002:150e list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q gc_a.bin "$W/o"; then ok provider-chosen-by-the-device-alpha; else bad "provider-chosen-by-the-device-alpha $rc"; fi
gp2 --id 8086:0001 list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q other_d.bin "$W/o"; then ok provider-chosen-by-the-device-beta; else bad "provider-chosen-by-the-device-beta $rc"; fi
gp2 list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "alpha" "$W/o" && grep -q "beta" "$W/o"; then ok several-providers-need-a-name-and-are-listed; else bad "several-providers-need-a-name-and-are-listed $rc"; fi
cp "$MAN" "$W/prov/gamma.json"
gp2 --id 1002:150e list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "alpha" "$W/o" && grep -q "gamma" "$W/o" && grep -qi "more than one" "$W/o"; then ok device-in-two-providers-is-refused-and-named; else bad "device-in-two-providers-is-refused-and-named $rc"; fi
rm -f "$W/prov/gamma.json"
gp2 --provider beta list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q other_d.bin "$W/o"; then ok provider-chosen-by-name; else bad "provider-chosen-by-name $rc"; fi
gp2 --provider nosuch list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 3 ] && grep -q "no-manifest" "$W/o" && grep -q "nosuch" "$W/o"; then ok unknown-provider-named; else bad "unknown-provider-named $rc"; fi
gp2 --provider ../alpha list >/dev/null 2>&1; [ $? -eq 2 ] && ok provider-name-is-not-a-path || bad provider-name-is-not-a-path
gp2 --id 8086:ffff list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "no-set" "$W/o"; then ok device-in-no-provider-is-no-set; else bad "device-in-no-provider-is-no-set $rc"; fi
$GPUFW --manifests "$W/prov" --manifest "$MAN" --root "$W/r" list >/dev/null 2>&1; [ $? -eq 0 ] && ok manifest-option-still-names-one-file || bad manifest-option-still-names-one-file
# gpufw holds nothing of any one vendor: no AMD id, name or directory in the tool
if grep -nEi '1002|150e|amd|strix|intel' "$root/tools/gpufw" "$root/tools/gpufw.py" "$root"/tools/gpufwlib/*.py "$root/schema/gpufw-manifest-1.schema.json" | grep -q .; then bad "gpufw-names-no-vendor: $(grep -nEi '1002|150e|amd|strix|intel' "$root/tools/gpufw" "$root/tools/gpufw.py" "$root"/tools/gpufwlib/*.py "$root/schema/gpufw-manifest-1.schema.json" | head -3)"; else ok gpufw-names-no-vendor; fi
# an install directory that is a plain file: its files are missing, not "bad"
newroot; : > "$W/r/amdgpu"
gp "$W/r" verify --set strix --json >"$W/nd.json" 2>/dev/null; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/nd.json" gc_a.bin)" = "missing missing" ]; then ok install-dir-that-is-a-file-means-missing; else bad "install-dir-that-is-a-file-means-missing $rc $(reason "$W/nd.json" gc_a.bin)"; fi
# an unsearchable directory is bad (cannot be read), never "missing"
if [ "$(id -u)" -eq 0 ]; then
	ok "unsearchable-dir-not-missing (skipped: root reads anything)"
else
	restore; newroot; gp "$W/r" fetch --set strix >/dev/null 2>&1; chmod 000 "$W/r/amdgpu"
	gp "$W/r" verify --set strix --json >"$W/us.json" 2>"$W/us.err"; rc=$?
	chmod 755 "$W/r/amdgpu"
	if [ $rc -eq 1 ] && [ "$(reason "$W/us.json" gc_a.bin)" = "bad bad-sha256" ] && ! grep -q Traceback "$W/us.err"; then ok unsearchable-dir-not-missing; else bad "unsearchable-dir-not-missing $rc $(reason "$W/us.json" gc_a.bin)"; fi
fi


# ---- links: a link is never a good file, and the directory is not read or written through one ----
newroot; gp "$W/r" fetch --set strix >/dev/null 2>&1
D=$W/r/amdgpu
rm -f "$D/gc_a.bin"; ln -s "$D/gc_b.bin" "$D/gc_a.bin"
gp "$W/r" verify --set strix --json >"$W/v.json" 2>/dev/null; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/v.json" gc_a.bin)" = "bad bad-sha256" ]; then ok verify-symlinked-file-named; else bad "verify-symlinked-file-named $rc $(reason "$W/v.json" gc_a.bin)"; fi
$PY "$here/py/validate.py" "$root/schema/gpufw-result-1.schema.json" "$W/v.json" >/dev/null 2>&1 && ok verify-symlink-json-valid-schema || bad verify-symlink-json-valid-schema
gp "$W/r" fetch --set strix >/dev/null 2>&1; rc=$?
if [ $rc -eq 0 ] && [ ! -L "$D/gc_a.bin" ] && [ "$(sha "$D/gc_a.bin")" = "$(sha "$FIX/src/gc_a.bin")" ]; then ok fetch-replaces-symlinked-file; else bad "fetch-replaces-symlinked-file $rc"; fi
newroot; mkdir -p "$W/elsewhere"; ln -s "$W/elsewhere" "$W/r/amdgpu"
gp "$W/r" fetch --set strix >"$W/o" 2>&1; rc=$?
if [ $rc -eq 1 ] && grep -q "symlink" "$W/o" && [ -z "$(ls "$W/elsewhere")" ]; then ok fetch-symlinked-dir-refused-named; else bad "fetch-symlinked-dir-refused-named $rc"; fi
gp "$W/r" verify --set strix >"$W/o" 2>&1; rc=$?
if [ $rc -eq 1 ] && grep -q "symlink" "$W/o"; then ok verify-symlinked-dir-refused-named; else bad "verify-symlinked-dir-refused-named $rc"; fi
cp "$FIX/src/gc_a.bin" "$W/elsewhere/"
gp "$W/r" list >"$W/o" 2>&1; rc=$?
if [ $rc -eq 1 ] && grep -q symlink "$W/o" && ! grep -q present "$W/o"; then ok list-linked-dir; else bad list-linked-dir; fi
gp "$W/r" fetch --id 1002:ffff >"$W/o" 2>&1; rc=$?
if [ $rc -eq 2 ] && grep -q "no-set" "$W/o" && grep -q "1002:ffff" "$W/o"; then ok unknown-id-no-set-named; else bad "unknown-id-no-set-named $rc"; fi

# ---- no firmware is committed -------------------------------------------------------------
n=$(find "$root" \( -path "$root/tests" -o -path "$root/build" -o -path "$root/tmp" -o -path "$root/.git" \) -prune -o -type f \( -name '*.bin' -o -name '*.fw' -o -name '*.ucode' \) -print | wc -l | tr -d ' ')
[ "$n" = 0 ] && ok no-firmware-blobs-in-repo || bad "no-firmware-blobs-in-repo ($n)"

[ $fail -eq 0 ] && echo "gpufw: all passed" || echo "gpufw: some tests failed"
exit $fail
