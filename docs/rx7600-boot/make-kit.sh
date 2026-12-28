#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
#
# make-kit.sh OUTDIR - make OUTDIR/kit from exactly one commit of the testboot repository, and add the payload strix-protected.
#   kit/                      the files of the commit (tools, payloads, schema, VERSION, tests/fixtures/protection.sha256)
#   OUTDIR/commit.sha256      sha256 of every file taken from the commit, before anything is added
#   OUTDIR/own.sha256         sha256 of the three files of strix-protected that are written here (this directory) and of the run.sh made
#   kit/COMMIT                the commit
# Refuses when OUTDIR/kit exists. The files of the commit are never edited: strix-protected is a new directory beside them, and its
# run.sh is the run.sh of the payload strix with the guard of the protection, hook_steps and hook_repair put in at three named lines.
set -eu
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/bin
LC_ALL=C
export PATH LC_ALL
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO=${TESTBOOT_REPO:?set TESTBOOT_REPO to a clone of the testboot repository}
WANT=df30e6246b27ac7a57216c098311c718b9059bad
die() { echo "make-kit: $1" >&2; exit 1; }
OUT=${1:?usage: make-kit.sh OUTDIR}
C=$(git -C "$REPO" rev-parse --verify "$WANT^{commit}") || die "no commit $WANT in $REPO: set TESTBOOT_REPO to a clone of the testboot repository that has it"
case $C in "$WANT"*) ;; *) die "$WANT resolved to $C: use the full name of the commit in make-kit.sh, or fix the clone" ;; esac
[ ! -e "$OUT/kit" ] || die "$OUT/kit exists: move it aside first (mv $OUT/kit $OUT/kit.old) and run again"
mkdir -p "$OUT"
N=$OUT/kit.new
rm -rf "${N:?}"
mkdir "$N"
git -C "$REPO" archive "$C" tools payloads schema VERSION tests/fixtures/protection.sha256 | tar -xpf - -C "$N"
echo "$C" > "$N/COMMIT"
(cd "$N" && find . -type f ! -name COMMIT | sort | while read -r f; do echo "$(sha256 -q "$f")  $f"; done) > "$OUT/commit.sha256"
# the nine protection files are the pinned ones
(cd "$N/payloads/protection" && for f in *; do echo "$(sha256 -q "$f")  $f"; done) | cmp - "$N/tests/fixtures/protection.sha256" ||
	die "the protection files differ from tests/fixtures/protection.sha256: this is not the reviewed commit; stop and tell the reviewer"
echo "ok   the protection files are the pinned ones"
P=$N/payloads/strix-protected
mkdir "$P"
cp "$HERE/strix-protected/payload.conf" "$HERE/strix-protected/prefetch.sh" "$P/"
chmod 755 "$P/prefetch.sh"
# run.sh: the payload strix's, with three lines put in (the guard at the start of payload_steps, hook_steps before the load,
# hook_repair after the last step), then the functions
awk '
	$0 == "payload_steps()" { instep = "signature" }
	instep == "signature" && $0 == "{" {
		print
		print "\tif ! [ -s \"$DATA/guard.sh\" ]; then row guard fail \"$DATA/guard.sh is missing or empty\"; return 0; fi"
		print "\t. \"$DATA/guard.sh\""
		print "\tguard_protection || { row protection fail \"a part of the protection is not in force: nothing is loaded\"; return 0; }"
		instep = "guarded"
		next
	}
	index($0, "\trunning amdgpu-load ") == 1 { print "\thook_steps"; nload++ }
	{ print }
	index($0, "\trow boot-guard info ") == 1 { print "\thook_repair"; nrep++ }
	END { if (nload != 1 || nrep != 1 || instep != "guarded") exit 1 }
' "$N/payloads/strix/run.sh" > "$P/run.sh" || die "the run.sh of the payload strix has not the three lines this expects: the kit changed; strix-protected has to be revised"
cat "$HERE/hook-steps.sh" >> "$P/run.sh"
sh -n "$P/run.sh" || die "the made run.sh does not parse: see hook-steps.sh"
(cd "$N" && for f in payloads/strix-protected/payload.conf payloads/strix-protected/prefetch.sh payloads/strix-protected/run.sh; do echo "$(sha256 -q "$f")  $f"; done) > "$OUT/own.sha256"
(cd "$N" && find . -type f | sort | while read -r f; do echo "$(sha256 -q "$f")  $f"; done) > "$OUT/kit.sha256"
(cd "$N" && mtree -c -k type,mode,link,sha256digest -n) > "$OUT/kit.mtree"
mv "$N" "$OUT/kit"
echo "kit made from $C in $OUT/kit: commit.sha256 (the commit's files), own.sha256 (strix-protected), kit.sha256 (all)"
