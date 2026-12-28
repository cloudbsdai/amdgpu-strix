#!/bin/sh
# test-gpufw-config.sh: gpufw.conf, the file gpufw reads. Every knob, every accepted value, the default and what
# an out-of-range value does; the one reader; the manual page and the schema. Fixture manifest and fake fetcher,
# no network, no root; scratch under TMPDIR.
# SPDX-License-Identifier: BSD-2-Clause
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
command -v python3 >/dev/null 2>&1 || { echo "python3 missing: install it (make install-deps)"; exit 1; }
mkdir -p "${TMPDIR:-$root/tmp}"
W=$(mktemp -d "${TMPDIR:-$root/tmp}/gpufwconf.XXXXXX") || exit 1
trap 'chmod -R u+rwx "$W" 2>/dev/null; rm -rf "$W"' EXIT
trap 'exit 130' HUP INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() { n=$1; shift; if "$@" >/dev/null 2>&1; then ok "$n"; else bad "$n"; fi; }
PY="python3 -I -B"
GPUFW="$root/tools/gpufw"
FIX=$W/fix
$PY "$here/py/gpufw_fixture.py" "$FIX"
export FAKE_SRC=$FIX/src
FETCHER=$here/providers/gpufw-fetch.fake.sh
chmod +x "$FETCHER"
MAN=$FIX/manifest.json
CONF=$W/gpufw.conf
gp() { r=$1; shift; $GPUFW --config "$CONF" --manifest "$MAN" --root "$r" --fetcher "$FETCHER" "$@"; }
conf() { printf '%s\n' "$@" > "$CONF"; }
newroot() { rm -rf "$W/r"; mkdir "$W/r"; }
val() { $PY "$here/py/gpufw_get.py" "$1" "$2" 2>/dev/null; }

# ---- the defaults: no file means every knob at its default --------------------------------------------
rm -f "$CONF"
$GPUFW --config "$CONF" config --json >"$W/c.json" 2>&1; rc=$?
[ $rc -eq 0 ] && ok config-absent-file-exit-0 || bad "config-absent-file-exit-0 $rc"
$PY "$here/py/validate.py" "$root/schema/gpufw-config-1.schema.json" "$W/c.json" >/dev/null 2>&1 && ok config-json-valid-schema || bad config-json-valid-schema
$PY -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
k = dict((x["name"], x) for x in d["knobs"])
assert sorted(k) == ["fetch", "slack", "timeout"], sorted(k)
assert k["timeout"]["default"] == 60 and k["timeout"]["value"] == 60 and k["timeout"]["min"] == 1 and k["timeout"]["max"] == 600
assert k["slack"]["default"] == 4096 and k["slack"]["value"] == 4096 and k["slack"]["min"] == 0 and k["slack"]["max"] == 1048576
assert k["fetch"]["default"] == "auto" and k["fetch"]["accepted"] == ["auto", "never"]
assert d["tool"]["version"]["major"] >= 0
' "$W/c.json" && ok config-defaults-and-ranges || bad config-defaults-and-ranges
$GPUFW --config "$CONF" config >"$W/c.txt" 2>&1
for w in timeout slack fetch 60 4096 auto never; do grep -q -- "$w" "$W/c.txt" && ok "config-text-shows-$w" || bad "config-text-shows-$w"; done
$GPUFW --config "$CONF" config --jsonl >"$W/c.jsonl" 2>&1
[ "$(wc -l < "$W/c.jsonl" | tr -d ' ')" = 1 ] && [ "$(val "$W/c.jsonl" event)" = config ] && ok config-jsonl-one-line || bad config-jsonl-one-line

# ---- every accepted value ------------------------------------------------------------------------------
for v in 1 2 60 599 600; do conf "timeout=$v"; [ "$($GPUFW --config "$CONF" config --json 2>/dev/null | $PY -I -c 'import json,sys; print([k["value"] for k in json.load(sys.stdin)["knobs"] if k["name"]=="timeout"][0])')" = "$v" ] && ok "timeout-accepts-$v" || bad "timeout-accepts-$v"; done
for v in 0 1 4096 1048575 1048576; do conf "slack=$v"; [ "$($GPUFW --config "$CONF" config --json 2>/dev/null | $PY -I -c 'import json,sys; print([k["value"] for k in json.load(sys.stdin)["knobs"] if k["name"]=="slack"][0])')" = "$v" ] && ok "slack-accepts-$v" || bad "slack-accepts-$v"; done
for v in auto never; do conf "fetch=$v"; [ "$($GPUFW --config "$CONF" config --json 2>/dev/null | $PY -I -c 'import json,sys; print([k["value"] for k in json.load(sys.stdin)["knobs"] if k["name"]=="fetch"][0])')" = "$v" ] && ok "fetch-accepts-$v" || bad "fetch-accepts-$v"; done
conf '# a comment' '' 'timeout="90"' '  slack=0  '
$GPUFW --config "$CONF" config >/dev/null 2>&1 && ok config-quotes-comments-blank-lines || bad config-quotes-comments-blank-lines

# ---- every refusal: bad-config, status 1, the knob and the accepted values named -----------------------
refused() { # refused NAME LINE... WORD: the config is refused with bad-config, status 1, and the message names WORD
	n=$1; w=$2; shift 2
	conf "$@"
	$GPUFW --config "$CONF" config >"$W/o" 2>&1; rc=$?
	if [ $rc -eq 1 ] && grep -q bad-config "$W/o" && grep -q -- "$w" "$W/o"; then ok "refused-$n"; else bad "refused-$n $rc $(head -c 200 "$W/o")"; fi
}
refused timeout-zero timeout timeout=0
refused timeout-601 timeout timeout=601
refused timeout-negative timeout timeout=-1
refused timeout-leading-zero timeout timeout=060
refused timeout-word timeout timeout=slow
refused timeout-empty timeout timeout=
refused timeout-float timeout timeout=1.5
refused slack-too-big slack slack=1048577
refused slack-negative slack slack=-4
refused slack-word slack slack=lots
refused fetch-latest fetch fetch=latest
refused fetch-empty fetch fetch=
refused fetch-upper fetch fetch=AUTO
refused unknown-knob verify verify=yes
refused unknown-knob-return-be return_be return_be=yes
refused duplicate timeout timeout=5 timeout=6
refused no-equals line "just words"
refused spaces-around-equals line "timeout = 5"
refused unterminated-quote line 'timeout="5'
# a refusal names the file and the accepted range
conf timeout=601; $GPUFW --config "$CONF" config >"$W/o" 2>&1
grep -q "$CONF" "$W/o" && grep -q "1 to 600" "$W/o" && ok refusal-names-file-and-range || bad refusal-names-file-and-range
# nothing is fetched under a refused config
newroot; conf timeout=0; gp "$W/r" fetch --set strix >/dev/null 2>&1; rc=$?
[ $rc -eq 1 ] && [ ! -e "$W/r/amdgpu/gc_a.bin" ] && ok refused-config-fetches-nothing || bad "refused-config-fetches-nothing $rc"
gp "$W/r" verify --set strix >/dev/null 2>&1; [ $? -eq 1 ] && ok refused-config-stops-verify || bad refused-config-stops-verify
# an unreadable config
if [ "$(id -u)" -eq 0 ]; then
	ok "unreadable-config-refused (skipped: root reads anything)"
else
	conf timeout=5; chmod 000 "$CONF"
	$GPUFW --config "$CONF" config >"$W/o" 2>&1; rc=$?
	chmod 644 "$CONF"
	if [ $rc -eq 1 ] && grep -q bad-config "$W/o" && grep -q "cannot read" "$W/o" && ! grep -q Traceback "$W/o"; then ok unreadable-config-refused; else bad "unreadable-config-refused $rc"; fi
fi
ln -s "$W/missing.conf" "$W/dangling.conf"
$GPUFW --config "$W/dangling.conf" config >"$W/o" 2>&1; rc=$?
[ $rc -eq 1 ] && grep -q bad-config "$W/o" && ok dangling-config || bad dangling-config
# a directory is not a config
mkdir -p "$W/dir.conf"; $GPUFW --config "$W/dir.conf" config >"$W/o" 2>&1; rc=$?
[ $rc -eq 1 ] && grep -q bad-config "$W/o" && ok config-that-is-a-directory-refused || bad "config-that-is-a-directory-refused $rc"
# the environment names the file too
conf timeout=601; GPUFW_CONFIG="$CONF" $GPUFW config >/dev/null 2>&1; [ $? -eq 1 ] && ok env-names-the-config || bad env-names-the-config

# ---- the knobs do what they say -------------------------------------------------------------------------
# fetch=never: fetching refuses, naming the reason, placing nothing; --from still works; checking still works
conf fetch=never; newroot
gp "$W/r" fetch --set strix --json >"$W/n.json" 2>"$W/n.err"; rc=$?
if [ $rc -eq 3 ] && grep -q fetch-disabled "$W/n.err" && [ ! -e "$W/r/amdgpu/gc_a.bin" ]; then ok fetch-never-refuses-named; else bad "fetch-never-refuses-named $rc"; fi
gp "$W/r" fetch --set strix --from "$FIX/src" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] && [ -f "$W/r/amdgpu/gc_a.bin" ] && ok fetch-never-allows-from-dir || bad "fetch-never-allows-from-dir $rc"
gp "$W/r" verify --set strix >/dev/null 2>&1; [ $? -eq 0 ] && ok fetch-never-verify-works || bad fetch-never-verify-works
gp "$W/r" fetch --set strix -n >/dev/null 2>&1; [ $? -eq 0 ] && ok fetch-never-dry-run-works || bad fetch-never-dry-run-works
gp "$W/r" fetch --set strix >/dev/null 2>&1; [ $? -eq 0 ] && ok fetch-never-good-set-needs-no-fetch || bad fetch-never-good-set-needs-no-fetch
conf fetch=auto; newroot; gp "$W/r" fetch --set strix >/dev/null 2>&1; [ $? -eq 0 ] && ok fetch-auto-fetches || bad fetch-auto-fetches
# timeout: the transfer program is told the seconds (in process, with a stand-in fetch(1): the tool runs the absolute one)
LIMITS=$W/limits.out
$PY "$here/py/gpufw_limits_unit.py" "$root/tools/gpufw.py" "$MAN" "$FIX/src" >"$LIMITS" 2>&1
grep -q "^ok   the timeout of gpufw.conf reaches the transfer" "$LIMITS" && ok timeout-reaches-the-transfer || bad timeout-reaches-the-transfer
grep -q "^ok   the absolute program was run with the timeout" "$LIMITS" && ok default-timeout-reaches-the-transfer || bad default-timeout-reaches-the-transfer

# ---- one reader, named constants -------------------------------------------------------------------------
cat "$root/tools/gpufw" "$root/tools/gpufw.py" "$root"/tools/gpufwlib/*.py > "$W/code"
[ "$(grep -c '^def read_config' "$W/code")" = 1 ] && ok one-config-reader || bad one-config-reader
[ "$(grep -c 'read_config(' "$W/code")" = 2 ] && ok config-read-in-one-place || bad "config-read-in-one-place: $(grep -c 'read_config(' "$W/code")"
for c in TIMEOUT_MIN TIMEOUT_MAX TIMEOUT_DEFAULT SLACK_MIN SLACK_MAX SLACK_DEFAULT FETCH_AUTO FETCH_NEVER; do
	[ "$(grep -c "^[A-Z_, ]*${c}[A-Z_, ]* = \|^$c = " "$W/code")" = 1 ] && ok "constant-$c-defined-once" || bad "constant-$c-defined-once"
done
if grep -nE '\b(600|1048576|4096)\b' "$W/code" | grep -v '^[0-9]*:\(TIMEOUT\|SLACK\)' | grep -q .; then bad no-literal-knob-values-outside-the-constants; else ok no-literal-knob-values-outside-the-constants; fi

# ---- the manual page, the sample and the schema --------------------------------------------------------------
check man-gpufw-conf-lints-clean mandoc -T lint "$root/man/gpufw.conf.5"
for w in timeout slack fetch "1 to 600" "0 to 1048576" 4096 auto never bad-config fetch-disabled latest GPUFW_CONFIG ACCEPTS Accepts Default; do
	grep -q -- "$w" "$root/man/gpufw.conf.5" && ok "man-conf-documents-$w" || bad "man-conf-documents-$w"
done
grep -q "gpufw.conf" "$root/man/gpufw.8" && ok man-gpufw-points-to-the-conf-page || bad man-gpufw-points-to-the-conf-page
for w in bad-config fetch-disabled no-set symlink --config; do grep -q -- "$w" "$root/man/gpufw.8" && ok "man-gpufw-documents-$w" || bad "man-gpufw-documents-$w"; done
check sample-is-readable-by-the-reader $GPUFW --config "$root/etc/gpufw.conf.sample" config
[ "$($GPUFW --config "$root/etc/gpufw.conf.sample" config --json | $PY -I -c 'import json,sys; print(all(k["value"] == k["default"] for k in json.load(sys.stdin)["knobs"]))')" = True ] && ok sample-is-every-default || bad sample-is-every-default
$PY -c 'import json,sys; json.load(open(sys.argv[1]))' "$root/schema/gpufw-config-1.schema.json" >/dev/null 2>&1 && ok schema-config-is-json || bad schema-config-is-json

[ $fail -eq 0 ] && echo "gpufw config: all passed" || echo "gpufw config: some tests failed"
exit $fail
