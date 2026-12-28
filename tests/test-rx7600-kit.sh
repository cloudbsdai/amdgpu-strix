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
[ -n "${TESTBOOT_REPO:-}" ] || { echo "skip: set TESTBOOT_REPO to a clone of the testboot repository"; exit 0; }
export TESTBOOT_REPO
REPO=$TESTBOOT_REPO
if ! git -C "$REPO" cat-file -e df30e62^{commit} 2> /dev/null; then echo "skip: no commit df30e62 in $REPO"; exit 0; fi
if sh "$root/docs/rx7600-boot/make-kit.sh" "$d/out" > "$d/make.txt" 2>&1; then ok "make-kit makes the kit"; else bad "make-kit failed: $(tail -2 "$d/make.txt")"; exit 1; fi
doc=$root/docs/test-boot-rx7600.md
verify='(cd "$OUT/kit" && LC_ALL=C mtree -f ../kit.mtree) || exit 1'
if grep -Fxq "    $verify" "$doc"; then ok "documented inventory comparison"; else bad "inventory command differs"; fi
inventory_matches() (cd "$1/kit" && LC_ALL=C mtree -f ../kit.mtree)
if inventory_matches "$d/out"; then ok "unchanged kit matches"; else bad "kit inventory differs"; fi

# The pinned archive contains no links. Add one before indexing a second kit.
cp -R "$root/docs/rx7600-boot" "$d/fixture"
sed -i '' '/^echo .* > .*COMMIT"$/a\
ln -s COMMIT "$N/reference"
' "$d/fixture/make-kit.sh"
sh "$d/fixture/make-kit.sh" "$d/probe" > "$d/probe.log" 2>&1 || exit 1
kit=$d/probe/kit
[ -L "$kit/reference" ] && inventory_matches "$d/probe" || exit 1
detect_change() {
	if inventory_matches "$d/probe" > "$d/difference" 2>&1; then bad "missed $1"; else ok "detected $1"; fi
}
mode=$(stat -f %Lp "$kit/COMMIT")
chmod u+x "$kit/COMMIT"
detect_change mode
chmod "$mode" "$kit/COMMIT"
cp "$kit/COMMIT" "$d/saved"
printf X | dd of="$kit/COMMIT" conv=notrunc 2>/dev/null
detect_change byte
cp "$d/saved" "$kit/COMMIT"
ln -sf VERSION "$kit/reference"
detect_change link
ln -sf COMMIT "$kit/reference"
inventory_matches "$d/probe" || exit 1
if [ "$(cat "$d/out/kit/COMMIT")" = "$(git -C "$REPO" rev-parse df30e62)" ]; then ok "the kit is exactly that commit"; else bad "COMMIT differs"; fi
if [ ! -s "$d/out/commit.sha256" ]; then bad "commit.sha256 is missing or empty"
elif (cd "$d/out/kit" && while read -r h f; do [ "$(sha256 -q "$f")" = "$h" ] || echo "$f"; done < ../commit.sha256) | grep -q .; then bad "a file of the commit differs from commit.sha256"
else ok "every file of the commit matches commit.sha256"; fi
if [ "$(wc -l < "$d/out/own.sha256" | tr -d ' ')" = 3 ]; then ok "own.sha256 lists the three files of the payload"; else bad "own.sha256 is not three lines"; fi
P=$d/out/kit/payloads/strix-protected
for f in payload.conf prefetch.sh run.sh; do [ -s "$P/$f" ] && ok "strix-protected/$f exists" || bad "strix-protected/$f is missing"; done
if grep -q 'guard_protection' "$P/run.sh" && grep -q '^	hook_steps$' "$P/run.sh" && grep -q '^	hook_repair$' "$P/run.sh"; then ok "run.sh has the guard and the two hook calls"; else bad "run.sh lacks the guard or a hook call"; fi
for w in /usr/local/sbin/gpufw /usr/local/share/gpufw/ /usr/local/etc/gpufw.conf.sample /usr/local/share/man/man8/gpufw.8 /usr/local/share/man/man5/gpufw.conf.5; do
	if grep -Fqx "writes $w" "$P/payload.conf"; then ok "payload.conf declares $w"; else bad "payload.conf does not declare $w"; fi
done
doc=$root/docs/test-boot-rx7600.md
for t in 'Do not arm before the BMC' 'a status query has shown that they work' 'mv "$OUT/$n" "$OUT/$n.old"' 'After the test boot (finished' 'private inventory' 'boot-guard.txt' 'Keep the recovery text' 'ARM-ID-PRINTED-BY-THE-ARM' 'bectl activate -T failed' 'a T is still set' 'testboot clear failed' 'keep_last 20' 'CHK=/path/to/checkout' 'bectl-before.txt' 'amdgpu load rc 0' 'Undo, in a new shell' 'inputs.sha256' 'bectl-names-before.txt' 'bectl activate -T "$BE"' 'BE=strix-protected-test-$ARMID' 'clear "$ARMID" --yes' 'crash dump in progress' 'without checking them'; do
	if grep -Fq "$t" "$doc"; then ok "the plan names $t"; else bad "the plan does not name $t"; fi
done
kl=$(grep -n 'printf .*keep_last 20' "$doc" | head -n 1 | cut -d: -f1)
arm=$(grep -n 'K arm -P strix-protected' "$doc" | head -n 1 | cut -d: -f1)
arm2=$(grep -n 'K arm -P strix-protected' "$doc" | tail -n 1 | cut -d: -f1)
if [ -n "$kl" ] && [ -n "$arm" ] && [ "$kl" -lt "$arm" ]; then ok "the keep_last line comes before the first arm line"; else bad "the keep_last line does not come before the first arm line"; fi
sh1=$(grep -n 'shutdown -r now' "$doc" | head -n 1 | cut -d: -f1)
cmp2=$(grep -n 'cmp - \$OUT/inputs.sha256' "$doc" | tail -n 1 | cut -d: -f1)
if [ -n "$sh1" ] && [ -n "$arm" ] && [ -n "$cmp2" ] && [ "$cmp2" -gt "$arm2" ] && [ "$sh1" -gt "$cmp2" ]; then ok "the inputs are compared again after the arm, and the reboot line comes last"; else bad "the plan lacks the second inputs check after the arm or the reboot comes before it"; fi
if grep -Fq 'echo "keep_last 20" >>' "$doc"; then bad "the plan appends with a bare echo"; else ok "the append starts on a new line"; fi
if grep -F 'echo "stop:' "$doc" | grep -F 'bectl activate cloudbsd-base' | grep -q .; then bad "a stop message of the plan names bectl activate cloudbsd-base"; else ok "no stop message of the plan names bectl activate cloudbsd-base"; fi
if grep -F 'echo "stop: the inputs changed' "$doc" | grep -Fq 'disarm'; then ok "the post-arm stop message sends the reader to the disarm"; else bad "the post-arm stop message does not name the disarm"; fi
if grep -Eq '(^|[^0-9.])[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}([^0-9]|$)|[0-9a-f]{0,4}::[0-9a-f]{1,4}' "$doc"; then bad "the plan holds an IPv4 or IPv6 address"; else ok "the plan holds no IP address (a host name is for the reader to keep out: it is not checked)"; fi
chk=$(grep -n 'K check -P strix-protected' "$doc" | head -n 1 | cut -d: -f1)
if [ -n "$chk" ] && [ "$chk" -lt "$(grep -n 'xargs sha256 > ' "$doc" | head -n 1 | cut -d: -f1)" ] && [ "$chk" -lt "$(grep -n 'doas test -f /var/db/testboot/testboot.conf' "$doc" | head -n 1 | cut -d: -f1)" ]; then ok "testboot check is the first command that touches the kit"; else bad "testboot check does not come first"; fi
# the move-away snippet of the plan, run in a temporary OUT
fa=$(grep -n '^      (' "$doc" | head -n 1 | cut -d: -f1)
fb=$(grep -n '^      )' "$doc" | head -n 1 | cut -d: -f1)
if [ -n "$fa" ] && [ -n "$fb" ] && [ "$fb" -gt "$fa" ]; then
	sed -n "${fa},${fb}p" "$doc" > "$d/mvaway.sh"
	run_mv() { mkdir -p "$d/mv/$1"; ( cd "$d/mv/$1" && for n in $2; do mkdir -p "$n"; done; env OUT="${3-$d/mv/$1}" sh "$d/mvaway.sh" 2>&1; echo "RC=$?"; ); }
	if run_mv one "fwroot" | grep -q 'RC=0' && [ -d "$d/mv/one/fwroot.old" ] && [ ! -e "$d/mv/one/fwroot" ]; then ok "the move-away moves fwroot"; else bad "the move-away does not move fwroot"; fi
	if run_mv both "fwroot fwroot.old" | grep -q 'RC=1' && [ -d "$d/mv/both/fwroot" ]; then ok "the move-away stops when fwroot.old exists and leaves fwroot"; else bad "the move-away does not stop when fwroot.old exists"; fi
	if run_mv mods "modules" | grep -q 'RC=0' && [ -d "$d/mv/mods/modules.old" ]; then ok "the move-away moves modules too"; else bad "the move-away does not move modules"; fi
	if run_mv noout "fwroot" "" | grep -q 'stop: OUT is not set'; then ok "the move-away refuses an unset OUT"; else bad "the move-away runs with OUT unset"; fi
else bad "the move-away snippet was not found in the plan"; fi
# the disarm lines of the plan, run against a stand-in bectl
a=$(grep -n '^    \[ "\$ARMID" != ARM-ID-PRINTED-BY-THE-ARM \]' "$doc" | head -n 1 | cut -d: -f1)
b=$(grep -n 'testboot clear failed' "$doc" | head -n 1 | cut -d: -f1)
if [ -n "$a" ] && [ -n "$b" ]; then
	sed -n "${a},${b}p" "$doc" > "$d/disarm.sh"
	mkdir -p "$d/stub"
	printf '#!/bin/sh\nexec "$@"\n' > "$d/stub/doas"
	printf '#!/bin/sh\ncase "$1" in activate) [ "$BECTL_MODE" = activatefail ] && exit 1; exit 0 ;; list) case "$BECTL_MODE" in fail) exit 1 ;; armed) printf "x\\tNR\\n y\\tT\\n" ;; *) printf "x\\tNR\\n" ;; esac ;; esac\n' > "$d/stub/bectl"
	printf '#!/bin/sh\n[ "$TESTBOOT_MODE" = fail ] && exit 1\necho cleared\n' > "$d/stub/testboot"
	chmod +x "$d/stub/doas" "$d/stub/bectl" "$d/stub/testboot"
	mkdir -p "$d/stubkit/kit/tools" && cp "$d/stub/testboot" "$d/stubkit/kit/tools/testboot"
	run_disarm() { env PATH="$d/stub:$PATH" BECTL_MODE="$1" TESTBOOT_MODE="${2:-}" OUT="$d/stubkit" ARMID=id1 sh -e "$d/disarm.sh" 2>&1; echo "RC=$?"; }
	if run_disarm fail | grep -q 'could not check bectl list' && ! run_disarm fail | grep -q 'cleared' && run_disarm fail | grep -q 'RC=1'; then ok "the disarm stops when bectl list fails"; else bad "the disarm does not stop when bectl list fails"; fi
	if run_disarm armed | grep -q 'a T is still set' && ! run_disarm armed | grep -q 'cleared' && run_disarm armed | grep -q 'RC=1'; then ok "the disarm stops when a T is still set"; else bad "the disarm does not stop when a T is still set"; fi
	if run_disarm activatefail | grep -q 'bectl activate -T failed' && ! run_disarm activatefail | grep -q 'cleared' && run_disarm activatefail | grep -q 'RC=1'; then ok "the disarm stops when bectl activate -T fails"; else bad "the disarm does not stop when bectl activate -T fails"; fi
	if run_disarm none fail | grep -q 'testboot clear failed' && run_disarm none fail | grep -q 'RC=1'; then ok "the disarm stops when testboot clear fails"; else bad "the disarm does not stop when testboot clear fails"; fi
	if run_disarm none | grep -q 'cleared' && run_disarm none | grep -q 'RC=0'; then ok "the disarm clears when no T is left"; else bad "the disarm does not clear when no T is left"; fi
	if env PATH="$d/stub:$PATH" BECTL_MODE=none OUT="$d/stubkit" ARMID=ARM-ID-PRINTED-BY-THE-ARM sh -e "$d/disarm.sh" 2>&1 | grep -q 'not edited'; then ok "the disarm refuses the unedited placeholders"; else bad "the disarm accepts the unedited placeholders"; fi
else bad "the disarm block was not found in the plan"; fi
if grep -Eq '/home/[a-z]|/Users/' "$doc"; then bad "the plan holds an absolute home path"; else ok "the plan holds no absolute home path"; fi
early=$(sed -n 's/^EARLY_SECONDS=//p' "$d/out/kit/payloads/protection/rc.deadman" | head -n 1 | tr -d "\"'")
run=$(sed -n 's/^deadman //p' "$P/payload.conf" | head -n 1)
okv=1
case $early in ''|*[!0-9]*) bad "EARLY_SECONDS of the kit's rc.deadman is not a plain integer: '$early'"; okv= ;; esac
case $run in ''|*[!0-9]*) bad "deadman of payload.conf is not a plain integer: '$run'"; okv= ;; esac
if [ -n "$okv" ]; then
	if [ $((early % 60)) -ne 0 ]; then bad "EARLY_SECONDS $early is not whole minutes"
	else
		em=$((early / 60))
		if grep -Eq "(^|[^0-9])$run minutes" "$doc" && grep -Eq "(^|[^0-9])$em minutes" "$doc"; then ok "the plan names the kit dead-man ($run) and the early one ($em) minutes"; else bad "the plan does not name $run and $em minutes"; fi
		if tr '\n' ' ' < "$doc" | grep -Eo 'dead-man[^.|]{0,40}' | grep -Eo '[0-9]+ minutes' | grep -Evx "($run|$em) minutes" | grep -q .; then bad "a dead-man in the plan has another number of minutes than $run or $em"; else ok "every dead-man time in the plan is $run or $em minutes"; fi
	fi
fi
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
