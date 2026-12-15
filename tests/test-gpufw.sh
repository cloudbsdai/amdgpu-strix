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
GPUFW="python3 -I -B $root/tools/gpufw"
PY="python3 -I -B"
FIX=$W/fix
$PY "$here/py/gpufw_fixture.py" "$FIX"
export FAKE_SRC=$FIX/src
FETCHER=$here/providers/gpufw-fetch.fake.sh
chmod +x "$FETCHER"
MAN=$FIX/manifest.json
gp() { # gp ROOTDIR args...: run gpufw against the fixture manifest and the fake fetcher
	r=$1; shift
	$GPUFW --manifest "$MAN" --root "$r" --fetcher "$FETCHER" "$@"
}
leftovers() { if find "$1" -name '.gpufw*' ! -name '.gpufw.lock' | grep -q .; then return 1; fi; return 0; }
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
for w in fetch verify status list convert --json --jsonl --manifest --root --set --id --from --fetcher -n; do
	if grep -Eq -- "(^|[[:space:]])$w([[:space:],]|\$)" "$W/help"; then ok "help-names-$w"; else bad "help-names-$w"; fi
done
$GPUFW --version >"$W/ver" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -Eq '^gpufw [0-9]+\.[0-9]+\.[0-9]+$' "$W/ver"; then ok version-line; else bad "version-line $rc $(cat "$W/ver")"; fi
newroot
gp "$W/r" list --json >"$W/list.json" 2>&1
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
gp "$W/r" fetch --set strix --json >"$W/f2.json" 2>&1; rc=$?
after=$(ls -li "$D" | sort)
[ $rc -eq 0 ] && ok rerun-exit-0 || bad "rerun-exit-0 $rc"
[ "$before" = "$after" ] && ok rerun-files-untouched || bad rerun-files-untouched
[ "$(count_action "$W/f2.json" present)" = 3 ] && ok rerun-all-present || bad rerun-all-present
FAKE_NET_DOWN=1 gp "$W/r" fetch --set strix >/dev/null 2>&1; [ $? -eq 0 ] && ok rerun-needs-no-network || bad rerun-needs-no-network

# ---- verify and status -------------------------------------------------------------------
gp "$W/r" verify --set strix --json >"$W/v.json" 2>&1; rc=$?
[ $rc -eq 0 ] && ok verify-good-exit-0 || bad "verify-good-exit-0 $rc"
chmod u+w "$D/gc_a.bin"; printf 'tampered' >> "$D/gc_a.bin"
gp "$W/r" verify --set strix --json >"$W/v.json" 2>&1; rc=$?
[ $rc -eq 1 ] && ok verify-corrupt-exit-1 || bad "verify-corrupt-exit-1 $rc"
[ "$(reason "$W/v.json" gc_a.bin)" = "bad bad-sha256" ] && ok verify-corrupt-named || bad "verify-corrupt-named: $(reason "$W/v.json" gc_a.bin)"
gp "$W/r" fetch --set strix --json >"$W/f3.json" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ "$(sha "$D/gc_a.bin")" = "$(sha "$FIX/src/gc_a.bin")" ]; then ok fetch-repairs-corrupt-file; else bad "fetch-repairs-corrupt-file $rc"; fi
[ "$(reason "$W/f3.json" gc_a.bin)" = "replaced -" ] && ok fetch-repair-says-replaced || bad "fetch-repair-says-replaced: $(reason "$W/f3.json" gc_a.bin)"
rm -f "$D/gc_b.bin"
gp "$W/r" verify --set strix --json >"$W/v.json" 2>&1; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/v.json" gc_b.bin)" = "missing missing" ]; then ok verify-missing-named; else bad "verify-missing-named $rc"; fi
gp "$W/r" fetch --set strix >/dev/null 2>&1
gp "$W/r" status --set strix >"$W/s.txt" 2>&1; rc=$?
if [ $rc -eq 0 ] && grep -q gc_a.bin "$W/s.txt"; then ok status-lists-files; else bad "status-lists-files $rc"; fi
gp "$W/r2" verify --set strix >/dev/null 2>&1; [ $? -eq 1 ] && ok verify-nothing-installed-exit-1 || bad verify-nothing-installed-exit-1

# ---- dry run and device resolution ---------------------------------------------------------
newroot
gp "$W/r" fetch --id 1002:150e -n --json >"$W/n.json" 2>&1; rc=$?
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
gp "$W/r" fetch --set strix --json >"$W/t.json" 2>&1; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/t.json" gc_b.bin)" = "failed truncated" ]; then ok truncated-refused-named; else bad "truncated-refused-named $rc $(reason "$W/t.json" gc_b.bin)"; fi
[ ! -e "$W/r/amdgpu/gc_b.bin" ] && ok truncated-not-installed || bad truncated-not-installed
check truncated-no-temp-leftovers leftovers "$W/r"
# longer than the pinned size
restore; newroot
cat "$W/pristine/gc_b.bin" "$W/pristine/gc_b.bin" > "$FIX/src/gc_b.bin"
gp "$W/r" fetch --set strix --json >"$W/t.json" 2>&1; rc=$?
if [ $rc -eq 1 ] && [ "$(reason "$W/t.json" gc_b.bin)" = "failed oversize" ]; then ok oversize-refused-named; else bad "oversize-refused-named $rc $(reason "$W/t.json" gc_b.bin)"; fi
check oversize-no-temp-leftovers leftovers "$W/r"
# a required file the source does not have
restore; newroot; rm -f "$FIX/src/gc_b.bin"
gp "$W/r" fetch --set strix --json >"$W/m.json" 2>&1; rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/m.json" gc_b.bin)" = "failed source-missing" ]; then ok missing-required-exit-3-named; else bad "missing-required-exit-3-named $rc $(reason "$W/m.json" gc_b.bin)"; fi
[ -f "$W/r/amdgpu/gc_a.bin" ] && ok missing-other-files-still-placed || bad missing-other-files-still-placed
# an optional file the source does not have is skipped
restore; newroot; rm -f "$FIX/src/opt_c.bin"
gp "$W/r" fetch --set strix --json >"$W/m.json" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ "$(reason "$W/m.json" opt_c.bin)" = "skipped-optional optional-absent" ]; then ok missing-optional-skipped; else bad "missing-optional-skipped $rc $(reason "$W/m.json" opt_c.bin)"; fi
# network failure
restore; newroot
FAKE_NET_DOWN=1 gp "$W/r" fetch --set strix --json >"$W/net.json" 2>"$W/net.err"; rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/net.json" gc_a.bin)" = "failed fetch-failed" ]; then ok network-failure-exit-3-named; else bad "network-failure-exit-3-named $rc $(reason "$W/net.json" gc_a.bin)"; fi
[ ! -e "$W/r/amdgpu/gc_a.bin" ] && ok network-failure-nothing-installed || bad network-failure-nothing-installed
check network-failure-no-temp-leftovers leftovers "$W/r"
[ "$(reason "$W/net.json" opt_c.bin)" = "failed fetch-failed" ] && ok network-failure-optional-still-fails || bad network-failure-optional-still-fails
gp "$W/r" fetch --set strix --fetcher "$W/no-such-fetcher" >"$W/o" 2>&1; rc=$?
[ $rc -eq 3 ] && ok missing-fetcher-exit-3 || bad "missing-fetcher-exit-3 $rc"

# ---- --from DIR --------------------------------------------------------------------------
restore; newroot
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/pristine" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && [ -f "$W/r/amdgpu/gc_a.bin" ] && ok from-dir-places || bad "from-dir-places $rc"
newroot; mkdir "$W/part"; cp "$W/pristine/gc_a.bin" "$W/part/"
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/part" --json >"$W/p.json" 2>&1; rc=$?
if [ $rc -eq 3 ] && [ "$(reason "$W/p.json" gc_b.bin)" = "failed source-missing" ]; then ok from-dir-missing-named; else bad "from-dir-missing-named $rc"; fi
$GPUFW --manifest "$MAN" --root "$W/r" fetch --set strix --from "$W/nodir" >/dev/null 2>&1; [ $? -eq 3 ] && ok from-dir-absent-exit-3 || bad from-dir-absent-exit-3

# ---- bad manifests are refused before anything is touched --------------------------------
for cf in notjson:"not JSON" schema2:"reads schema" slash:"plain file name" dotdot:"plain file name" http:"https://" shortsha:"64 lower case hex" dupname:"appears twice" nosize:"positive integer" negsize:"positive integer" strver:"version must be" baddevice:"nosuchset" baddir:"one plain directory name"; do
	c=${cf%%:*}; frag=${cf#*:}
	$PY "$here/py/gpufw_mutate.py" "$MAN" "$W/m-$c.json" $c
	newroot
	$GPUFW --manifest "$W/m-$c.json" --root "$W/r" --fetcher "$FETCHER" fetch --json >"$W/bm.json" 2>"$W/bm.err"; rc=$?
	if [ $rc -eq 1 ] && grep -q 'bad-manifest' "$W/bm.err" && grep -q -- "$frag" "$W/bm.err"; then ok "manifest-$c-refused"; else bad "manifest-$c-refused $rc $(head -c 200 "$W/bm.err")"; fi
	[ -z "$(ls -A "$W/r")" ] && ok "manifest-$c-touches-nothing" || bad "manifest-$c-touches-nothing"
done
$GPUFW --manifest "$W/nonexistent.json" --root "$W/r" fetch >"$W/o" 2>&1; rc=$?
[ $rc -eq 3 ] && ok manifest-absent-exit-3 || bad "manifest-absent-exit-3 $rc"

# ---- another run holds the lock ------------------------------------------------------------
restore; newroot; mkdir -p "$W/r/amdgpu"
$PY -c '
import fcntl, subprocess, sys
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))
' "$W/r/amdgpu/.gpufw.lock" $GPUFW --manifest "$MAN" --root "$W/r" --fetcher "$FETCHER" fetch --set strix >"$W/lock.out" 2>&1
[ $? -eq 4 ] && ok lock-held-exit-4 || bad "lock-held-exit-4 $(cat "$W/lock.out")"

# ---- convert: the line manifest of this repo becomes a gpufw manifest -----------------------
$GPUFW convert "$root/firmware/devices.manifest" --version 2026.12.1 >"$W/conv.json" 2>"$W/conv.err"; rc=$?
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
$GPUFW convert "$W/nonexistent" >/dev/null 2>&1; [ $? -eq 3 ] && ok convert-absent-input-exit-3 || bad convert-absent-input-exit-3
# the shipped manifest is the conversion of the line manifest: nothing typed by hand
if [ -f "$root/firmware/gpufw-manifest.json" ]; then
	sv=$($PY "$here/py/gpufw_get.py" "$root/firmware/gpufw-manifest.json" version.string)
	$GPUFW convert "$root/firmware/devices.manifest" --version "$sv" >"$W/conv2.json" 2>&1
	cmp -s "$W/conv2.json" "$root/firmware/gpufw-manifest.json" && ok shipped-manifest-is-the-conversion || bad shipped-manifest-is-the-conversion
	$PY "$here/py/validate.py" "$root/schema/gpufw-manifest-1.schema.json" "$root/firmware/gpufw-manifest.json" >/dev/null 2>&1 && ok shipped-manifest-valid-schema || bad shipped-manifest-valid-schema
else
	bad shipped-manifest-present
fi
# the dry run for the Strix ID resolves the real set, offline
newroot
$GPUFW --manifest "$root/firmware/gpufw-manifest.json" --root "$W/r" fetch --id 1002:150e -n --json >"$W/real.json" 2>&1; rc=$?
wp=$(count_action "$W/real.json" would-place)
wantn=$(awk '($1=="file" || $1=="optional") && $2=="strix"' "$root/firmware/devices.manifest" | wc -l | tr -d ' ')
[ $rc -eq 0 ] && [ "$wantn" -gt 0 ] && [ "$wp" = "$wantn" ] && ok real-manifest-dryrun-resolves-strix || bad "real-manifest-dryrun-resolves-strix $rc $wp of $wantn"

# ---- docs ------------------------------------------------------------------------------
check man-page-lints-clean mandoc -T lint "$root/man/gpufw.8"
grep -q 'gpufw' "$root/README.md" && ok readme-describes-gpufw || bad readme-describes-gpufw
for w in "--json" "--jsonl" "bad-sha256" "truncated" "source-missing" "fetch-failed" "bad-manifest" "EXIT STATUS"; do
	grep -q -- "$w" "$root/man/gpufw.8" && ok "man-documents-$w" || bad "man-documents-$w"
done
for s in manifest result event; do
	$PY -c 'import json,sys; json.load(open(sys.argv[1]))' "$root/schema/gpufw-$s-1.schema.json" >/dev/null 2>&1 && ok "schema-$s-is-json" || bad "schema-$s-is-json"
done

# ---- no firmware is committed -------------------------------------------------------------
n=$(find "$root" \( -path "$root/tests" -o -path "$root/build" -o -path "$root/tmp" -o -path "$root/.git" \) -prune -o -type f \( -name '*.bin' -o -name '*.fw' -o -name '*.ucode' \) -print | wc -l | tr -d ' ')
[ "$n" = 0 ] && ok no-firmware-blobs-in-repo || bad "no-firmware-blobs-in-repo ($n)"

[ $fail -eq 0 ] && echo "gpufw: all passed" || echo "gpufw: some tests failed"
exit $fail
