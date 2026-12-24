<!-- SPDX-License-Identifier: BSD-2-Clause -->
<!-- Copyright (c) 2026 REVYTECH, Inc. -->
# One test boot of the patched amdgpu on an RX 7600

One one-shot test boot environment answers what two branches still owe a real run:

- agent/strix-dcfp (#2610): the patched module (the DC_FP guards of the overlay series, including the dcn32 clock-table
  guard) attaches to the RX 7600 and sets a mode.
- agent/strix-gpufw-hook (#2611): `strix-amdgpu install`, the devd rule and `strix-amdgpu attach` (what rc.d runs) do
  their work as root on a real device, with the real kld provider, the real gpufw and the real network check.

This is a dry-run plan: nothing in it is armed or run. The boot comes after the basalt landing, when the coordinator
says so, and a reviewer reads this plan first. Test boots and reboots are covered by the standing go, also while the
owner is away; nobody loads a module or reboots by hand outside the steps below.

## What the boot can and cannot show

- The host is the arm64 test machine that holds the card, a Radeon RX 7600 (Navi 33, 1002:7480), a test target of the
  package: every `strix-amdgpu` command below takes `--test-device`. No amd64 host has an RX 7600, so the amd64 patched
  module is not covered by this boot; that run needs such a host.
- The RX 7600 takes the dcn32 path, which is the path the patches change.
- **No monitor is confirmed on the card.** The run therefore records what does not need one, and treats a lit panel as
  not provable: the panel check answers `nodisplay` when every connector reads disconnected, or `unknown` when it cannot
  tell, and that is a pass for attach and the guard; it is never reported as a lit panel. What is recorded:
  1. the **devd attach event of vgapci** as the hook received it: the hook writes one line, `hook event: vendor V device D
     class C, enable=on|off, rc-done=yes|no`, to syslog for every event it gets. The boot-time event (queued by the
     kernel, worked through by devd before the network and the rc script) must show `rc-done=no` and do nothing; the
     event of the detach and attach in step 04 must show `rc-done=yes` and act;
  2. **the order of devd and the rc script**: the syslog lines of devd, of the hook, of the rc script's attach, and the
     modification time of `/var/run/strix_amdgpu.boot-done`, in one listing sorted by time;
  3. **which files were fetched**: the manifest file list with sha256 of `/boot/firmware/amdgpu` before and after each
     step, and the transfer lines of the install and attach output;
  4. **verify**: `gpufw --id 1002:7480 verify --json` before the install, after it, after the repair;
  5. **the panel check's answer** and `/var/db/strix-amdgpu/panel.evidence` (connector names and states, modeset lines);
  6. **a second load** (`strix-amdgpu load` with the driver loaded): nothing is loaded again, the answer is lit,
     nodisplay or "cannot tell", and the boot guard is the same file as before.

## Before the boot (nothing is loaded and nothing is rebooted)

Everything runs under one scratch directory that belongs to the operator, never under `/tmp`:

    DATE=$(date +%Y%m%d)                       # the day of the boot
    OUT=$HOME/work/gpu/tmp/amdgpu-testboot-$DATE
    mkdir -p "$OUT" && test -d "$OUT" && echo "$OUT"     # a non-empty path, or stop

1. **A committed and pushed tree of both branches.** Use a disposable branch, so the worktree checks of step 4 pass:

       git -C <amdgpu-strix clone> worktree add -b boot/rx7600-$DATE $OUT/tree origin/agent/strix-gpufw-hook
       git -C $OUT/tree merge --no-ff origin/agent/strix-dcfp      # resolve any conflict, then it is committed
       git -C $OUT/tree push origin boot/rx7600-$DATE
       cd $OUT/tree && make test && make build     # every suite passes; build/stage is the package tree, build/server the release dir

2. **The modules** the boot loads: amdgpu.ko, drm.ko, ttm.ko, dmabuf.ko, built for the exact kernel the test BE boots,
   with the overlay patch series applied, linked by LLD (a GNU-linked module will not unload):

       build/stage/usr/local/sbin/strix-amdgpu build --out $OUT/modules
       sha256 $OUT/modules/*.ko > $OUT/modules.sha256

   The test BE must boot a kernel with the same `uname -K` and ident as the running one (`uname -K; uname -i`), because
   the tool refuses a module built for another. `testbootctl arm` installs a kernel into the BE: use the source tree
   that built the running kernel (the revision is in `uname -v`) and its objdir, so no kernel is rebuilt for this
   boot. If no tree has that revision, stop and say so: the module and the kernel must not change in the same boot.

3. **A local prebuilt directory**, so that `install` in the boot installs these modules and builds nothing. The index
   is signed with a throwaway key, named to the tool with `STRIX_PREBUILT_PUBKEY` and
   `STRIX_PREBUILT_PUBKEY_OVERRIDE=1` (the console records that):

       K=$(uname -K); I=$(uname -i); A=$(uname -p)
       mkdir $OUT/release && cp -R build/server/. $OUT/release/
       tar -cf $OUT/release/modules-$I-$K.tar -C $OUT/modules amdgpu.ko dmabuf.ko drm.ko ttm.ko
       printf 'module %s %s %s %s %s modules-%s-%s.tar\n' "$A" "$K" "$I" "$(wc -c < $OUT/release/modules-$I-$K.tar)" \
           "$(sha256 -q $OUT/release/modules-$I-$K.tar)" "$I" "$K" > $OUT/release/index
       openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $OUT/test.key
       openssl pkey -in $OUT/test.key -pubout -out $OUT/test.pub
       openssl dgst -sha256 -sign $OUT/test.key -out $OUT/release/index.sig $OUT/release/index
       cp $OUT/test.pub $OUT/release/test.pub

   (`uname -p` names the architecture the way the index wants it only on hosts where it prints `arm64` or `amd64`;
   otherwise take the name from `strix-amdgpu --test-device check`.)

4. **The kit's preconditions**, all of them, from `testbootctl check`: load, no Fable agent, no build running, a dump
   device (`dumpon -l`), every worktree committed and pushed, the dead-man marker, the normal BE running and active.
   Also check Jenkins (`ci_overview`: no build on this host), query Honcho for "panic reboot test boot", and tell every
   other agent. If the check refuses, those clear before the boot; this plan does not work around it.

5. **The rc script** is written to `$OUT/amdgpu_rx7600_test` (the text is under "In the boot" below) and made
   executable: `chmod 755 $OUT/amdgpu_rx7600_test && test -x $OUT/amdgpu_rx7600_test`.

6. **Arm the one-shot BE.** The name says what it tests: `BE=amdgpu-rx7600-test-$DATE-1`.

       testbootctl arm --src <kernel source tree> --be $BE --kernel amdgpu-rx7600 --kernconf GENERIC --objdir <objdir> \
           --rc-script $OUT/amdgpu_rx7600_test --sysrc strix_amdgpu_enable=YES

   The package's own rc script is **enabled** in the test BE: that is the path a user has. At the boot of the BE the package
   files are in place but nothing is installed yet (no module, no state), so the boot attach refuses ("not installed"),
   and it leaves the boot-done mark all the same. With the rc variable off the rc script would never run attach, no mark
   would be made and the hook would ignore every event, so the plan would stop at step 05 with a false finding.
   `arm` clones the normal BE into `$BE`, installs the kernel as `/boot/amdgpu-rx7600`, installs the rc script into
   `/usr/local/etc/rc.d`, sets rc.conf, and activates `$BE` for the next boot only (`bectl activate -t`).

7. **Stage the package and the marker into the BE** (mount it again, change nothing else, unmount). The marker is what
   the rc script checks before it touches anything:

       doas bectl mount $BE /var/tmp/amdgpu-be
       doas make -C $OUT/tree install DESTDIR=/var/tmp/amdgpu-be YES=1
       doas cp -R $OUT/release /var/tmp/amdgpu-be/var/tmp/amdgpu-release
       echo "$BE" | doas tee /var/tmp/amdgpu-be/var/db/amdgpu-test-boot > /dev/null   # root-owned marker: the BE this plan armed
       test "$(cat /var/tmp/amdgpu-be/var/db/amdgpu-test-boot)" = "$BE"
       doas sysrc -f /var/tmp/amdgpu-be/etc/rc.conf devd_enable=YES
       # the test-boot protection, from the kit's own files and unchanged (testboot, payloads/protection): the panic tunables
       # and the supervisor that starts the early dead-man, watchdogd with its pretimeout panic and the KILL stop signal
       printf '%s\n' 'PROT=<testboot kit>/payloads/protection' 'die() { echo "protection: $1" >&2; exit 1; }' \
           '. $PROT/protect.sh' '"$@"' > $OUT/prot.sh
       doas sh $OUT/prot.sh prot_stage /var/tmp/amdgpu-be
       doas sh $OUT/prot.sh prot_precheck /var/tmp/amdgpu-be     # exit 0, or do not arm
       doas bectl umount $BE

   The files of `payloads/protection` belong to the testboot kit repository, which lands them; this plan names them and
   does not copy or edit them. The protection payload is on the testboot repository's branch `agent/2433-protection-payload` (commit 4441779) and is
   being reviewed. **Do not arm until it has landed** and `prot_precheck` passes.
   (`$OUT/prot.sh` only defines `die`, which the kit's functions call, and runs the function it is given; the kit's files are
   not copied or edited.) With the protection staged, a panic, a hung shutdown or a boot that never reaches the script ends in
   a reboot into the normal BE: the loader file sets the panic tunables, the supervisor starts the early dead-man before
   `/etc/rc`, and watchdogd runs with `--softtimeout-action panic,printf --pretimeout-action panic,printf -s 10 -t 180`
   and is stopped with KILL, so nothing disarms the timer. The kit's checks (`testbootctl check` and the payload's own
   precheck) must pass; if either does not, do not arm.

## In the boot: the rc script

It runs once, as root, after the network is up. It refuses to do anything unless the root-owned marker names the running
BE and the running kernel is the one this plan installed. Its results go to a directory the script creates as root
(`/var/log/amdgpu-test`, mode 0700, in the BE) and are copied out after the boot. `step` runs one command, records the
command line, its own exit status and the dmesg lines since the step began, and returns the command's status.

**Stop rule.** The first step that does not end as its table row says stops the run: no later step runs, the script writes
`STOPPED-AT` with the step name and reboots (the kit's protection also reboots on a panic, a hang or a boot that never
reaches the script). A stopped run is a finding; it is never retried by the script. A second attempt needs a reviewer.

    #!/bin/sh
    # PROVIDE: amdgpu_rx7600_test
    # REQUIRE: NETWORKING devd strix_amdgpu
    # KEYWORD: nojail
    . /etc/rc.subr
    name=amdgpu_rx7600_test
    rcvar=amdgpu_rx7600_test_enable
    start_cmd="${name}_start"
    stop_cmd=":"
    R=/var/log/amdgpu-test
    REL=/var/tmp/amdgpu-release
    FW=/boot/firmware/amdgpu
    DONE=/var/run/strix_amdgpu.boot-done
    SA="/usr/local/sbin/strix-amdgpu --test-device"
    ID="vendor=0x1002 device=0x7480"
    WAIT_LOAD_SECONDS=120
    INSTALL_TRIES=3
    guard()
    {
    	[ -f /var/db/amdgpu-test-boot ] || { logger -t amdgpu_rx7600_test "no marker: not a test boot"; return 1; }
    	[ "$(sysctl -n kern.bootfile)" = /boot/amdgpu-rx7600/kernel ] || { logger -t amdgpu_rx7600_test "not the test kernel"; return 1; }
    	[ "$(bectl list -H | awk '$2 ~ /R/ {print $1}')" = "$(cat /var/db/amdgpu-test-boot)" ] || { logger -t amdgpu_rx7600_test "not the armed BE"; return 1; }
    }
    step() # step NAME COMMAND...: record the command, run it, keep its status
    {
    	_n=$1; shift
    	dmesg | tail -n 1 > "$R/$_n.mark"
    	echo "command: $*" > "$R/$_n.out"
    	"$@" >> "$R/$_n.out" 2>&1; _rc=$?
    	echo "exit=$_rc" >> "$R/$_n.out"
    	dmesg > "$R/$_n.dmesg"; kldstat > "$R/$_n.kldstat"
    	( cd $FW 2>/dev/null && sha256 -r * ) > "$R/$_n.files" 2>&1
    	return $_rc
    }
    stop_at()
    {
    	echo "$1" > "$R/STOPPED-AT"
    	{ dmesg; kldstat; ls -l /dev/dri; } > "$R/99-final.out" 2>&1
    	shutdown -r now
    	return 1
    }
    wait_loaded()
    {
    	_i=0
    	while [ $_i -lt $WAIT_LOAD_SECONDS ]; do kldstat -q -m amdgpu && return 0; sleep 1; _i=$((_i + 1)); done
    	return 1
    }
    amdgpu_rx7600_test_start()
    {
    	guard || return 1
    	mkdir -m 700 "$R" || return 1
    	{ date -u; uname -a; bectl list; kldstat; pciconf -lv; sysctl kern.bootfile kern.ident; dumpon -l; } > "$R/00-context.out" 2>&1
    	# what devd and the rc script did before this script: the hook's own lines, the order, the mark
    	# devd starts before syslogd: the hook's line for the boot-time event is in the kernel message buffer, the later ones in the log
    	{ dmesg -a; cat /var/log/messages; } 2>&1 | grep -E 'devd|strix-amdgpu|strix_amdgpu' > "$R/00-boot-events.out"
    	ls -lT $DONE > "$R/00-boot-done.out" 2>&1
    	step 01-check $SA check || { stop_at 01-check; return 1; }
    	n=0
    	until step 02-install-$n env STRIX_PREBUILT_URL=file://$REL STRIX_PREBUILT_PUBKEY=$REL/test.pub \
    		STRIX_PREBUILT_PUBKEY_OVERRIDE=1 $SA --url file://$REL install; do
    		n=$((n + 1)); [ $n -lt $INSTALL_TRIES ] || { stop_at 02-install; return 1; }
    	done
    	step 03-verify gpufw --id 1002:7480 verify --json || { stop_at 03-verify; return 1; }
    	# a set that needs repair, then a real device event: a rescan sends none for a device that is already there,
    	# so the card's own vgapci is detached and attached again, which is the event the rule matches
    	rm -f $FW/gc_11_0_2_me.bin
    	CARD=$(pciconf -l | awk -F@ -v id="$ID" 'index($0, id) {print $1; exit}')
    	echo "card=$CARD" > "$R/04-card.out"
    	grep -q '^attach' /usr/local/etc/devd/strix-amdgpu.conf && echo "rule ok" >> "$R/04-card.out"
    	step 04-devd-attach sh -c "devctl detach $CARD && devctl attach $CARD" || { stop_at 04-devd-attach; return 1; }
    	wait_loaded; step 05-loaded kldstat -m amdgpu || { stop_at 05-loaded; return 1; }
    	{ dmesg -a; cat /var/log/messages; } 2>&1 | grep -E 'strix-amdgpu' > "$R/05-hook-event.out"
    	step 06-load-again $SA load || { stop_at 06-load-again; return 1; }
    	step 07-rc-attach service strix_amdgpu onestart || { stop_at 07-rc-attach; return 1; }
    	printf 'X' >> $FW/gc_11_0_2_pfp.bin
    	step 08-attach-repair $SA attach --auto --wait 60 || { stop_at 08-attach-repair; return 1; }
    	step 09-uninstall-dry $SA --dry-run uninstall || { stop_at 09-uninstall-dry; return 1; }
    	{ dmesg; kldstat; ls -l /dev/dri; } > "$R/99-final.out" 2>&1
    	shutdown -r now
    }
    load_rc_config $name
    : ${amdgpu_rx7600_test_enable:=YES}
    run_rc_command "$1"

The devd rule is the installed one: the real event of the detach and attach of vgapci runs the command the rule names,
never a command read from a file the script wrote. The corruption of step 08 is made after the driver is loaded, so it
exercises the repair path of an attach with the driver already loaded (verify, fetch, verify, then the panel check).

## What each step must show

Each step covers one of three paths, named in its row: **boot** (the package's rc script attach at boot, and the hook's
event before it), **hook** (devd's attach event of vgapci after the rc script has ended, the driver not loaded) and
**loaded** (the driver already loaded: a second load or a second card).

| Step | Expected |
|---|---|
| 00 context | the test kernel, the armed BE running (flag R), the dump device set |
| 00 boot events (boot) | the hook line for the event that devd worked through at boot: `rc-done=no` and "the rc script has not finished in this boot", no kldload; devd started before the rc script of the package, whose boot attach refused "not installed" (nothing is installed in the BE yet) and ended with the mark file |
| 01 check | exit 0, the RX 7600 found as a test target |
| 02 install | exit 0 within three runs (each run keeps what the one before fetched): "using the prebuilt modules ... sha256 verified" (no source build), the firmware fetched by gpufw and verified, the state written |
| 03 verify | exit 0, every file listed `placed` or `present` with its pinned hash |
| 04 devd attach (hook) | exit 0, the rule in place, a hook line with `rc-done=yes` and the vendor, device and class of the card, the removed file back with its pinned hash |
| 05 loaded (hook) | amdgpu is in `kldstat` within the wait |
| 06 load again (loaded) | exit 0, "amdgpu is already loaded", the panel answer (`nodisplay` or a "cannot tell"), nothing loaded twice, the boot guard file unchanged or absent |
| 07 rc attach (loaded) | exit 0, the same through the real rc script: an attach that finds the driver loaded |
| 08 attach, one file corrupt (loaded) | exit 0: verify, one fetch, verify, the panel check; the file is back with its pinned hash |
| 09 uninstall dry run | lists the fetched firmware files among those it would remove; no staging directory is left by the install |
| 99 final | `/dev/dri` has the card's nodes; dmesg has no panic and no firmware refusal |

A dark or lit panel cannot be told without a monitor: `dark` is reported only with a failure line, a display core failure
or a backlight at zero, and any of them in dmesg is a finding. The record of the modeset is `panel.evidence`, the lines of
`dmesg | grep -iE 'amdgpu|drm'` since step 04 and `ls -l /dev/dri`. If a monitor is connected before the boot, the
panel row can say `lit`, and that is then recorded as such.

## After the boot: back to the normal environment

The rc script reboots; the one-shot flag is consumed by that reboot, so the next boot is the normal BE again.

1. `bectl list` shows the normal BE **NR** and `$BE` neither active nor running; `sysctl kern.bootfile` is the normal
   kernel. If not, `bectl activate <normal BE>` and reboot (a test-boot action: no Fable agent running).
2. `testbootctl verify` marks the record verified.
3. Copy the results out of the BE (`doas bectl mount $BE /var/tmp/amdgpu-be`, copy `var/log/amdgpu-test` to
   `$OUT/results`, `doas bectl umount $BE`), put the filled table into the status page and post it as comments on
   #2610 and #2611.
4. Destroy the BE once the results are copied out: `doas bectl destroy -F $BE` (only the normal BE is kept).

A hang or panic before the script finishes ends in the protection's reboot (the loader tunables, the early watchdog or the
early dead-man) into the normal BE; the BE then holds whatever steps finished, and the failure is the finding.
