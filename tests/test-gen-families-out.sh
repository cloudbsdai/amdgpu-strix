#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# gen-families.sh --out names the file to write: a directory is refused and nothing
# is written inside it. Needs no Mesa checkout.
set -eu
SRC=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/var/tmp}/genfam-out.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir "$T/outdir"
rc=0
sh "$SRC/tools/gen-families.sh" --mesa "$T/nomesa" --out "$T/outdir" > "$T/log" 2>&1 || rc=$?
[ "$rc" = 2 ] || { echo "FAIL: a directory as --out exited $rc, not 2" >&2; cat "$T/log" >&2; exit 1; }
grep -Fq 'is a directory' "$T/log" || { echo 'FAIL: the refusal does not say the output is a directory' >&2; exit 1; }
if grep -q '^gen-families: wrote' "$T/log"; then echo 'FAIL: success was reported for a directory' >&2; exit 1; fi
[ -z "$(ls -A "$T/outdir")" ] || { echo 'FAIL: something was written inside the directory' >&2; exit 1; }
echo 'ok   gen-families refuses a directory as --out and writes nothing'
