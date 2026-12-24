<!-- SPDX-License-Identifier: BSD-2-Clause -->
<!-- Copyright (c) 2026 REVYTECH, Inc. -->
# One test boot of the patched amdgpu on an RX 7600

One one-shot test boot environment answers what two branches still owe a real run:

- agent/strix-dcfp (#2610): the patched module (the DC_FP guards of the overlay series, including the dcn32 clock-table
  guard) attaches to the RX 7600 and sets a mode.
- agent/strix-gpufw-hook (#2611): `strix-amdgpu install`, the devd rule and `strix-amdgpu attach` (what rc.d runs) do
  their work as root on a real device, with the real kld provider, the real gpufw and the real network check.

This is a plan. Nothing in it has been run. Whoever schedules the boot runs it; nobody loads a module or reboots by
hand outside the steps below.

## What the boot can and cannot show

- The host is the arm64 test machine that holds the card, a Radeon RX 7600 (Navi 33, 1002:7480), a test target of the
  package: every `strix-amdgpu` command below takes `--test-device`. No amd64 host has an RX 7600, so the amd64 patched
  module is not covered by this boot; that run needs such a host.
- The RX 7600 takes the dcn32 path, which is the path the patches change.
- Whether the mode set can be judged lit depends on a display on the card's output. Ask first: is a display connected?
  Without one the tool reports `nodisplay` (a pass for attach, not a lit panel) and the evidence below (dmesg,
  `/dev/dri`, connector status) is what is recorded for the modeset.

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
           --rc-script $OUT/amdgpu_rx7600_test --sysrc strix_amdgpu_enable=NO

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
command line, its own exit status and the dmesg lines since the step began, and returns the command's status. After
a failed `install` nothing deliberate is changed.

    #!/bin/sh
    # PROVIDE: amdgpu_rx7600_test
    # REQUIRE: NETWORKING devd
    # KEYWORD: nojail
    . /etc/rc.subr
    name=amdgpu_rx7600_test
    rcvar=amdgpu_rx7600_test_enable
    start_cmd="${name}_start"
    stop_cmd=":"
    R=/var/log/amdgpu-test
    REL=/var/tmp/amdgpu-release
    FW=/boot/firmware/amdgpu
    SA="/usr/local/sbin/strix-amdgpu --test-device"
    ID="vendor=0x1002 device=0x7480"
    WAIT_LOAD_SECONDS=120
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
    	return $_rc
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
    	step 01-check $SA check
    	installed=1
    	# the install keeps the firmware it fetched, so a slow link finishes over a few runs; /bin/sh does not export
    	# assignments written before a function, so env sets the variables for the installer itself
    	for _try in 1 2 3; do
    		step 02-install-$_try env STRIX_PREBUILT_URL=file://$REL STRIX_PREBUILT_PUBKEY=$REL/test.pub \
    			STRIX_PREBUILT_PUBKEY_OVERRIDE=1 $SA --url file://$REL install && { installed=0; break; }
    	done
    	if [ $installed = 0 ]; then
    		step 03-status $SA --json status
    		# a set that needs repair, then a real device event: a rescan sends none for a device that is already there,
    		# so the card's own vgapci is detached and attached again, which is the event the rule matches
    		rm -f $FW/gc_11_0_2_me.bin
    		CARD=$(pciconf -l | awk -F@ -v id="$ID" 'index($0, id) {print $1; exit}')
    		echo "card=$CARD" > "$R/04-card.out"
    		grep -q '^attach' /usr/local/etc/devd/strix-amdgpu.conf && echo "rule ok" >> "$R/04-card.out"
    		step 04-devd-attach sh -c "devctl detach $CARD && devctl attach $CARD"
    		wait_loaded; step 05-loaded kldstat -m amdgpu
    		step 06-attach-loaded $SA attach --auto --wait 60
    		step 07-rc-attach service strix_amdgpu onestart
    		printf 'X' >> $FW/gc_11_0_2_pfp.bin
    		step 08-attach-repair $SA attach --auto --wait 60
    		step 09-uninstall-dry $SA --dry-run uninstall
    	fi
    	{ dmesg; kldstat; ls -l /dev/dri; } > "$R/99-final.out" 2>&1
    	shutdown -r now
    }
    load_rc_config $name
    : ${amdgpu_rx7600_test_enable:=YES}
    run_rc_command "$1"

The devd rule is the installed one: the real event of the detach and attach of vgapci runs the command the rule names, never a command read
from a file the script wrote. The corruption of step 08 is made after the driver is loaded, so it exercises the
repair path of an attach with the driver already loaded (verify, fetch, verify, then the panel check), which the real
event of step 04 cannot, because that path loads the driver.

## What each step must show

| Step | Pass |
|---|---|
| 00 context | the test kernel, the armed BE running (flag R), the dump device set |
| 01 check | exit 0, the RX 7600 found as a test target |
| 02 install | exit 0 within three runs (each run keeps what the one before fetched): "using the prebuilt modules ... sha256 verified" (no source build), the firmware fetched by gpufw and verified, the state written |
| 03 status | `installed` true, the firmware verified |
| 04 devd attach | exit 0, the rule in place, a syslog line from `strix-amdgpu hook`; the removed file is back with its pinned hash after the event |
| 05 loaded | amdgpu is in `kldstat` within the wait |
| 06 attach, driver loaded | exit 0, "amdgpu is already loaded", the panel result named (`lit`, `nodisplay`; never `dark`) |
| 07 rc attach | exit 0, the same through the real rc script |
| 08 attach, one file corrupt | exit 0: verify, one fetch, verify, the panel check; the file is back with its pinned hash |
| 09 uninstall dry run | lists the fetched firmware files among those it would remove |
| 99 final | `/dev/dri` has the card's nodes; dmesg has no panic and no firmware refusal |

The modeset record is: the `lit`/`nodisplay`/`dark`/`unknown` word and its evidence from step 06, the lines of
`dmesg | grep -iE 'amdgpu|drm'` since step 04, `ls -l /dev/dri`, and any framebuffer or console takeover line. A `dark`
result, a panic, or a refused firmware is a failure of the patched module or of the hook, and is reported with the
dmesg. A real event that does not arrive within the wait is also recorded as a failure; the rule's command is then
run by hand in a second boot, never while a real event may still be running.

## After the boot: back to the normal environment

The rc script reboots; the one-shot flag is consumed by that reboot, so the next boot is the normal BE again.

1. `bectl list` shows the normal BE **NR** and `$BE` neither active nor running; `sysctl kern.bootfile` is the normal
   kernel. If not, `bectl activate <normal BE>` and reboot (a test-boot action: no Fable agent running).
2. `testbootctl verify` marks the record verified.
3. Copy the results out of the BE (`doas bectl mount $BE /var/tmp/amdgpu-be`, copy `var/log/amdgpu-test` to
   `$OUT/results`, `doas bectl umount $BE`), put the filled table into the status page and post it as comments on
   #2610 and #2611.
4. Destroy the BE once the results are copied out: `doas bectl destroy -F $BE` (only the normal BE is kept).

A hang or panic before the script finishes ends in the loader-set reboot (or the dead-man revert) into the normal BE;
the BE then holds whatever steps finished, and the failure is the finding.
