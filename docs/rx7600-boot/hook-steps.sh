# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
#
# The checks of the devd hook, the boot-done mark and the rc script, appended by make-kit.sh to the run.sh of the kit's payload
# strix (which installs the package and loads the driver). make-kit.sh calls hook_steps before the step "amdgpu-load" and
# hook_repair after the last step of strix; the kit's own steps are not changed. The card is a test device that the hook
# accepts without a flag: cmd_load takes a listed test chip through hw_resolve, and only install and firmware want --test-device
# (tests/test-package.sh: "load on Navi 33 needs no flag once installed", "devd hook for Navi 33 loads").
HOOK_ID='vendor=0x1002 device=0x7480'
HOOK_WAIT_SECONDS=300   # the hook can wait about 60 s for IPv6 before it loads
HOOK_IDLE_SECONDS=120
HOOK_LOCK=/var/db/strix-amdgpu/lock
HOOK_GPUFW=/usr/local/sbin/gpufw   # rc's PATH has no /usr/local
HOOK_SETTLE_SECONDS=15
HOOK_MARK=/var/run/strix_amdgpu.boot-done
HOOK_FW=/boot/firmware/amdgpu

# hook_lines: the hook's own line for every event it received, from the kernel buffer and the log
hook_lines() { { dmesg -a; cat /var/log/messages; } 2> /dev/null | grep 'hook event' | sort -u; }
# hook_new FILE: the lines of hook_lines that are not in FILE (the lines of the cycle just made)
hook_new() { hook_lines > "$OUT/hook-all.tmp"; comm -13 "$1" "$OUT/hook-all.tmp"; }
# hook_cycle CARD: the card's own vgapci is detached and attached again, which is the event the rule matches
hook_cycle() { devctl detach "$1" && devctl attach "$1"; }
# hook_wait_idle: the hook still judges the panel after the module is listed, holding the lock: the next command waits for it
hook_wait_idle()
{
	_hi=0
	while [ -d "$HOOK_LOCK" ] && [ $_hi -lt $HOOK_IDLE_SECONDS ]; do sleep 1; _hi=$((_hi + 1)); done
	[ ! -d "$HOOK_LOCK" ]
}
hook_wait_loaded()
{
	_hi=0
	while [ $_hi -lt $HOOK_WAIT_SECONDS ]; do kldstat -q -n amdgpu && return 0; sleep 1; _hi=$((_hi + 1)); done
	return 1
}

# These steps run only in the payload's steps, which the kit starts in a test boot after the guard of the protection has found the
# test environment (init_rc is the supervisor, the panic tunables, the dead-man and the watchdog are in force); the guard at the start
# of payload_steps, which make-kit.sh puts in, returns before any of them otherwise.
hook_steps()
{
	_card=$(pciconf -l | awk -F@ -v id="$HOOK_ID" 'index($0, id) { print $1; exit }')
	if [ -z "$_card" ]; then row hook-card fail "no device with $HOOK_ID"; return 0; fi
	row hook-card info "$_card"
	cp /usr/local/etc/devd/strix-amdgpu.conf "$OUT/devd-rule.txt" 2> /dev/null
	if grep -q '^attach' "$OUT/devd-rule.txt" 2> /dev/null; then row hook-rule pass "the installed rule is an attach rule"; else row hook-rule fail "the installed devd rule is not an attach rule"; return 0; fi
	# the rule was installed by this boot: devd reads its rules at start
	service devd restart > "$OUT/devd-restart.txt" 2>&1
	sleep 2
	# 1. an event before the rc script of this boot has ended: the hook records it and does nothing
	rm -f "$HOOK_MARK"
	hook_lines > "$OUT/hook-lines-0.txt"
	running hook-before-rc "detach and attach of $_card with no boot-done mark: a hang or panic here leaves this row last"
	hook_cycle "$_card" > "$OUT/hook-cycle-1.txt" 2>&1
	sleep "$HOOK_SETTLE_SECONDS"
	hook_new "$OUT/hook-lines-0.txt" > "$OUT/hook-lines-1.txt"
	if ! grep -q 'rc-done=no' "$OUT/hook-lines-1.txt"; then
		row hook-before-rc fail "the hook wrote no line with rc-done=no for this event: $(tr '\n' '|' < "$OUT/hook-lines-1.txt")"
		return 0
	fi
	if kldstat -q -n amdgpu; then
		row hook-before-rc fail "the hook saw the event with rc-done=no, but amdgpu is loaded"
		return 0
	fi
	row hook-before-rc pass "the hook saw the event with rc-done=no and loaded nothing: $(tail -1 "$OUT/hook-lines-1.txt")"
	# 2. the rc script has ended in this boot (the mark is made as the attach of the rc script makes it; the rc script of this
	#    boot was not installed yet, so its real run is the repair step at the end): the event now loads the driver
	: > "$HOOK_MARK"
	hook_lines > "$OUT/hook-lines-1b.txt"
	running hook-after-rc "detach and attach of $_card with the boot-done mark: the hook fetches, verifies and loads"
	hook_cycle "$_card" > "$OUT/hook-cycle-2.txt" 2>&1
	if hook_wait_loaded; then
		row hook-after-rc pass "amdgpu is loaded after the event"
	else
		row hook-after-rc fail "amdgpu is not loaded $HOOK_WAIT_SECONDS s after the event"
	fi
	if hook_wait_idle; then row hook-idle pass "the hook has finished and released its lock"; else row hook-idle fail "the lock of the hook is still there after $HOOK_IDLE_SECONDS s"; fi
	hook_new "$OUT/hook-lines-1b.txt" > "$OUT/hook-lines-2.txt"
	if grep 'rc-done=yes' "$OUT/hook-lines-2.txt" | grep -q 'vendor 0x1002 device 0x7480 class 0x030000'; then
		row hook-event-record pass "$(grep 'rc-done=yes' "$OUT/hook-lines-2.txt" | tail -1)"
	else
		row hook-event-record fail "no hook line with rc-done=yes, vendor 0x1002, device 0x7480 and class 0x030000 for this event: $(tr '\n' '|' < "$OUT/hook-lines-2.txt")"
	fi
	( cd "$HOOK_FW" 2> /dev/null && sha256 -r ./* ) > "$OUT/fw-after-hook.sha256" 2>&1
	if "$HOOK_GPUFW" --id 1002:7480 verify --json > "$OUT/verify-after-hook.json" 2>&1; then row hook-verify pass "gpufw verify exit 0"; else row hook-verify fail "gpufw verify failed: see verify-after-hook.json"; fi
	return 0
}

# hook_repair: the real rc script with the driver loaded and one firmware file removed: an attach that finds the driver
# loaded, repairs the file from the network and judges the panel again; the boot guard stays as it was
hook_repair()
{
	_f=$(ls "$HOOK_FW" 2> /dev/null | head -1)
	if [ -z "$_f" ]; then row rc-repair fail "no firmware file in $HOOK_FW"; return 0; fi
	_h=$(sha256 -q "$HOOK_FW/$_f")
	rm -f "$HOOK_FW/$_f"
	rm -f "$HOOK_MARK"   # the mark of the harness is gone: only the rc script's attach can make it again
	running rc-repair "service strix_amdgpu onestart with $_f removed"
	service strix_amdgpu onestart > "$OUT/rc-repair.txt" 2>&1
	_rc=$?
	if [ -f "$HOOK_FW/$_f" ] && [ "$(sha256 -q "$HOOK_FW/$_f")" = "$_h" ] && [ "$_rc" = 0 ]; then
		row rc-repair pass "$_f is back with its hash; the rc script's attach exited 0: $(tail -1 "$OUT/rc-repair.txt")"
	else
		row rc-repair fail "rc $_rc; $_f present: $([ -f "$HOOK_FW/$_f" ] && echo yes || echo no): $(tail -2 "$OUT/rc-repair.txt" | tr '\n' '|')"
	fi
	if [ -f "$HOOK_MARK" ]; then row rc-mark pass "$HOOK_MARK exists"; else row rc-mark fail "no $HOOK_MARK"; fi
	if [ ! -d "$HOOK_LOCK" ]; then row rc-no-lock pass "no lock left"; else row rc-no-lock fail "a lock is left"; fi
	return 0
}
