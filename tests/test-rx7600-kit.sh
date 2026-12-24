#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test-rx7600-kit.sh: docs/rx7600-boot/make-kit.sh makes the kit from exactly one commit of the testboot repository, adds the payload
# strix-protected, and refuses a second make. Skipped when the testboot repository (TESTBOOT_REPO) or the commit is not on this host.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$here/..
: "${TMPDIR:=$root/tmp}"
mkdir -p "$TMPDIR" || exit 1
d=$(mktemp -d "$TMPDIR/rx7600kit.XXXXXX") || exit 1
trap 'rm -rf "${d:?}"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
TESTBOOT_REPO=${TESTBOOT_REPO:-$HOME/work/gpu/testboot}
export TESTBOOT_REPO
REPO=$TESTBOOT_REPO
if ! git -C "$REPO" cat-file -e df30e62^{commit} 2> /dev/null; then echo "skip: no commit df30e62 in $REPO"; exit 0; fi
if sh "$root/docs/rx7600-boot/make-kit.sh" "$d/out" > "$d/make.txt" 2>&1; then ok "make-kit makes the kit"; else bad "make-kit failed: $(tail -2 "$d/make.txt")"; exit 1; fi
if [ "$(cat "$d/out/kit/COMMIT")" = "$(git -C "$REPO" rev-parse df30e62)" ]; then ok "the kit is exactly that commit"; else bad "COMMIT differs"; fi
if [ ! -s "$d/out/commit.sha256" ]; then bad "commit.sha256 is missing or empty"
elif (cd "$d/out/kit" && while read -r h f; do [ "$(sha256 -q "$f")" = "$h" ] || echo "$f"; done < ../commit.sha256) | grep -q .; then bad "a file of the commit differs from commit.sha256"
else ok "every file of the commit matches commit.sha256"; fi
if [ "$(wc -l < "$d/out/own.sha256" | tr -d ' ')" = 3 ]; then ok "own.sha256 lists the three files of the payload"; else bad "own.sha256 is not three lines"; fi
P=$d/out/kit/payloads/strix-protected
for f in payload.conf prefetch.sh run.sh; do [ -s "$P/$f" ] && ok "strix-protected/$f exists" || bad "strix-protected/$f is missing"; done
if grep -q 'guard_protection' "$P/run.sh" && grep -q '^	hook_steps$' "$P/run.sh" && grep -q '^	hook_repair$' "$P/run.sh"; then ok "run.sh has the guard and the two hook calls"; else bad "run.sh lacks the guard or a hook call"; fi
if sh -n "$P/run.sh" && sh -n "$P/prefetch.sh"; then ok "the made scripts parse"; else bad "a made script does not parse"; fi
if cmp -s "$d/out/kit/payloads/strix/run.sh" "$(git -C "$REPO" show df30e62:payloads/strix/run.sh > "$d/strix-run.sh"; echo "$d/strix-run.sh")"; then ok "the kit's payload strix is untouched"; else bad "the kit's payload strix differs from the commit"; fi
if sh "$root/docs/rx7600-boot/make-kit.sh" "$d/out" > "$d/again.txt" 2>&1; then bad "a second make over an existing kit succeeded"; else ok "a second make is refused"; fi
if TESTBOOT_REPO="$d/none" sh "$root/docs/rx7600-boot/make-kit.sh" "$d/out2" > "$d/none.txt" 2>&1; then bad "a missing repository was accepted"; else ok "a missing repository is refused"; fi
# rehearsal of the staging in a throwaway directory: the kit's protection copy, stage and precheck, each precondition failing once
KIT=$d/out/kit
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/bin:$PATH
PD=/usr/local/share/testboot/payload/data
prot() { # prot FUNCTION ARG: a function of the kit's protect.sh, run on the throwaway clone
	( PROT=$KIT/payloads/protection; die() { echo "protection: $1" >&2; exit 1; }; . "$PROT/protect.sh"; "$@" ) > "$d/prot.out" 2>&1
}
M=$d/clone
mkdir -p "$M/boot" "$M/usr/sbin" "$M/usr/bin" "$M/sbin" "$M/etc/rc.conf.d" "$M$PD"
for f in usr/sbin/daemon usr/sbin/watchdogd usr/sbin/watchdog sbin/reboot etc/rc; do : > "$M/$f"; chmod 755 "$M/$f"; done
if prot prot_stage "$M"; then
	ok "the kit's protection stage works in a throwaway directory"
	prot prot_copy "$M$PD" && ok "the protection's boot side is copied into the clone's payload data"
	if prot prot_precheck "$M"; then ok "the precheck passes on the staged clone"; else bad "the precheck fails on the staged clone: $(cat "$d/prot.out")"; fi
	# each precondition once failing
	break_it() { # break_it NAME UNDO COMMAND: the precheck must refuse, and say so
		( eval "$3" )
		if prot prot_precheck "$M"; then bad "the precheck passes with $1"; else ok "the precheck refuses $1"; fi
		( eval "$2" )
	}
	cp "$M/boot/loader.conf.local" "$d/ll.save"
	break_it "no loader.conf.local" 'cp "$d/ll.save" "$M/boot/loader.conf.local"' 'rm "$M/boot/loader.conf.local"'
	break_it "a different supervisor" 'cp "$KIT/payloads/protection/rc.supervisor" "$M/etc/rc.testboot-supervisor"; chmod 555 "$M/etc/rc.testboot-supervisor"' 'chmod 755 "$M/etc/rc.testboot-supervisor"; echo x >> "$M/etc/rc.testboot-supervisor"'
	break_it "no dead-man" 'cp "$KIT/payloads/protection/rc.deadman" "$M/etc/rc.testboot-deadman"; chmod 555 "$M/etc/rc.testboot-deadman"' 'rm -f "$M/etc/rc.testboot-deadman"'
	break_it "no tunables in the payload data" 'cp "$KIT/payloads/protection/tunables" "$M$PD/tunables"' 'rm "$M$PD/tunables"'
	break_it "no guard.sh in the payload data" 'cp "$KIT/payloads/protection/guard.sh" "$M$PD/guard.sh"' 'rm "$M$PD/guard.sh"'
	break_it "no watchdogd in the clone" ': > "$M/usr/sbin/watchdogd"; chmod 755 "$M/usr/sbin/watchdogd"' 'rm "$M/usr/sbin/watchdogd"'
	break_it "no /etc/rc in the clone" ': > "$M/etc/rc"; chmod 755 "$M/etc/rc"' 'rm "$M/etc/rc"'
	cp "$M/etc/rc.conf.d/watchdogd" "$d/wd.save"
	break_it "a watchdog that is not enabled" 'cp "$d/wd.save" "$M/etc/rc.conf.d/watchdogd"' 'printf "watchdogd_enable=NO\n" > "$M/etc/rc.conf.d/watchdogd"'
	break_it "a loader file that changes the last file read" 'rm "$M/boot/loader.conf"' 'printf "local_loader_conf_files=\"x\"\n" > "$M/boot/loader.conf"'
	break_it "init_path set in the loader files" 'rm "$M/boot/loader.conf"' 'printf "init_path=\"/x\"\n" > "$M/boot/loader.conf"'
	if prot prot_precheck "$M"; then ok "the precheck passes again when everything is back"; else bad "the precheck fails after the undo: $(cat "$d/prot.out")"; fi
	# the stage refuses a clone that has loader.conf.local already
	if prot prot_stage "$M"; then bad "a second stage over a staged clone was accepted"; else ok "a second stage is refused"; fi
else
	echo "skip: the kit's stage refuses this scratch directory (the rehearsal did not run): $(head -1 "$d/prot.out")"
	REHEARSAL_SKIPPED=1
fi
[ $fail -eq 0 ] && echo "rx7600 kit tests passed${REHEARSAL_SKIPPED:+ (the rehearsal was skipped)}" || echo "rx7600 kit tests failed"
exit $fail
