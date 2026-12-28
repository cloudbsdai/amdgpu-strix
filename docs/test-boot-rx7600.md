<!-- SPDX-License-Identifier: BSD-2-Clause -->
<!-- Copyright (c) 2026 REVYTECH, Inc. -->
# One test boot of the package on an RX 7600

Status: prepared, not armed, nothing run. The boot comes after the readers of this plan have given their GO and when the machine
is quiet; the coordinator gives the word. A test boot is covered by the standing go, also while the owner is away.

What the boot is for: two branches owe a real run on a real card. agent/strix-gpufw-hook: `strix-amdgpu install`, the devd rule on
vgapci's attach event, the boot-done mark, the rc script and a repair, as root, with the real kld provider, the real gpufw and the
real network check. The card is a Radeon RX 7600 (Navi 33, 1002:7480) in the arm64 test machine. It is a *test device* of the package.

Why the hook and the rc script accept it: only `gate_hardware` (install and firmware) wants `--test-device`; `cmd_load`, which `attach`
and `hook` run, takes a listed test chip through `hw_resolve`. `tests/test-package.sh` shows it ("load on Navi 33 needs no flag once
installed", "devd hook for Navi 33 loads"). Nothing needs a knob, and the normal system gets no change.

What the boot cannot show: no amd64 host has an RX 7600, so the amd64 module of agent/strix-dcfp-guards needs another machine; on
this one the dcn32 guard is in the arm64 series already. **No monitor is confirmed on the card now** (one was connected on 2026-12-15): with none the panel check answers
`nodisplay` (every connector disconnected) or "cannot tell" and the run never calls that a lit panel; with one it can say `lit`.

## The kit: exactly one commit of the test-boot kit

The kit is the testboot repository at commit **df30e62** (`#2433 testboot: read the messages of an arm64 crash dump, judge the modules after the probe`), the tip that holds the protection payload and `tools/vmcore-msgbuf`,
made into a directory of its own with checksum lists, so that what runs is the commit and not a moving branch. The reviewers of the protection
files found no fault in their code; the kit merges after its own live boots, which this plan does not wait for. The kit's own tool
`tools/vmcore-msgbuf` reads a crash dump of this machine (`dmesg -M` cannot): wherever this plan reads a dump it uses that tool.

    OUT=$HOME/strix-rx7600-boot
    TESTBOOT_REPO=PATH-OF-A-CLONE-OF-THE-TESTBOOT-REPOSITORY sh docs/rx7600-boot/make-kit.sh $OUT    # refuses when $OUT/kit exists; move it aside to make it again

It writes `$OUT/kit` (the files of the commit and `COMMIT`), `$OUT/commit.sha256` (sha256 of every file taken from the commit,
before anything is added), `$OUT/own.sha256` (the three files of the payload added here) and `$OUT/kit.sha256` (all). It checks that
the nine files of `payloads/protection` are the ones pinned in `tests/fixtures/protection.sha256`.

The commit's files are not edited. The one thing added is the payload `strix-protected`, a directory beside them
(`docs/rx7600-boot/strix-protected`, `docs/rx7600-boot/hook-steps.sh`):

- `payload.conf`: the declarations of the kit's payload `strix` (the card must be 1002:7480, refuse amdgpu loaded, keep sddm and seatd out,
  dead-man 30 minutes, the paths the install writes, the gpufw files among them) and the one extra path `/var/run/strix_amdgpu.boot-done`;
- `prefetch.sh`: runs the kit's `strix` prefetch (build, firmware, signed prebuilt index) and the kit's protection copy, stage and precheck;
- `run.sh`: the `run.sh` of the kit's `strix`, with three lines put in by `make-kit.sh` (the guard of the protection at the start, `hook_steps`
  before the load, `hook_repair` after the last step) and the functions of `hook-steps.sh`.

The checksum lists are made from the tree that was read, so they alone cannot tell a kit of another tree: **`sha256 -q $OUT/commit.sha256` must be
`7c924bc39d6a2093909342f7b854fed8a9646ffeac8d217a264dc37f36a40e43`**, the digest of the list of the files of commit df30e62 as it is on 2026-12-24;
any other digest is another kit and nothing is armed. (`own.sha256` and `kit.sha256` are read out at the same time and kept with the results.)

Keep the generated `$OUT/kit.mtree` with the checksum lists. Before arming,
compare the extracted tree with this inventory of file types, modes, symbolic
link targets and regular file hashes. Stop if the comparison fails.

    (cd "$OUT/kit" && LC_ALL=C mtree -f ../kit.mtree) || exit 1

Before arming, and again on the day: `cat $OUT/kit/COMMIT` names df30e6246b27ac7a57216c098311c718b9059bad, the commit's files match
`$OUT/commit.sha256` (`cd $OUT/kit && sha256 -c`-style check: `while read -r h f; do [ "$(sha256 -q "$f")" = "$h" ] || echo "$f"; done < ../commit.sha256`
prints nothing), the files of the payload match `$OUT/own.sha256`, and the protection files match the pinned list (`make-kit.sh` did; run
`cd $OUT/kit/payloads/protection && for f in *; do echo "$(sha256 -q $f)  $f"; done | cmp - ../../tests/fixtures/protection.sha256`).

## What this boot builds on, and what was rehearsed

The kit's own payload `strix` ran on this card on 2026-12-15 (a recorded testboot result of that day): install, load, panel `lit`
(HDMI-A-1 connected and driven then, so this boot's panel row may say `lit` too), 0 `*ERROR*` lines, no panic, back on `cloudbsd-base`,
hygiene pass. `strix-protected` is that payload, unchanged, plus the protection and the hook checks; what it adds is what has never run.

Why the plan has the shape it has (points of the readers of an earlier plan, each met by using the kit as it is):

- **Protection first, arming last.** `testboot arm` clones, stages the payload (the protection included), runs the payload's precheck on the
  mounted clone, and only then sets the one-shot boot; a failed precheck refuses before anything is activated, so a reboot in between cannot
  land in an unprotected environment.
- **The kernel is the running one.** The clone is a clone of `cloudbsd-base`: it boots the kernel that is running (its ident is whatever `uname -i` prints), and the modules and
  the prebuilt index are made for `uname -K` and `uname -i` by the kit's prefetch (`strix-amdgpu build`); no kernel is installed.
- **No `/var/tmp` and no `/var/log` for the payload.** Both are datasets of their own, outside the boot environment. The payload's data is in
  `/usr/local/share/testboot/payload/data` and the results are written to `/var/db/testboot`, the shared state dataset of the machine (not a directory of the clone); `/var/log/messages` is only read, for the
  hook's lines, and the lines are scoped to each event by comparing the lines before and after it.
- **`/etc/rc` has no `/usr/local` in its PATH:** the steps call `/usr/local/sbin/gpufw`, and the kit's own steps call the tool by full path.
- **The hook's lock.** After the event the steps wait for the hook to release its lock (`hook-idle`, up to 120 s) before the next command loads
  or judges anything, and for the module to be listed up to 300 s (the fetch may wait 60 s for IPv6 here).
- **The protection's copied files.** `prefetch.sh` of `strix-protected` runs the kit's `prot_copy`, so the precheck finds `tunables`, `watchdog.flags`
  and `guard.sh` in the data.
- **The tunables.** The install writes the loader file after the loader has run; the kit's `strix` steps put `amdgpu_dcdebugmask` into the
  kernel environment before the load, and `hook_steps` run after that point, so the hook loads with the setting a user has.

Rehearsed here without arming (all of it is in `tests/test-rx7600-kit.sh` except the first two lines):

1. `testboot check -P strix-protected` on this host: ten lines, all `ok`.
2. The payload's own check with the built package: `device accepted: chip navi33 (1002:7480)`.
3. `make-kit.sh` makes the kit from the commit, the checksum lists agree with the files, the kit's payload `strix` equals the commit's, the made
   scripts parse and carry the guard and both hook calls; a second make and a missing repository are refused.
4. The kit's protection copy, stage and precheck, run on a throwaway directory with the files a clone needs and a fake root: the stage works, the
   precheck passes, and it refuses, one at a time: no `loader.conf.local`, a changed supervisor, no dead-man, no `tunables`, no `guard.sh`, no
   `watchdogd`, no `/etc/rc`, a watchdog that is not enabled, a loader file that changes the last file read, an `init_path`; and a second stage is refused.
5. The cleanup of `attach` under TERM and the hook's behaviour with the rc variable in every place rc reads it are in the hook tests of the package.

Not rehearsed: the dry run of `testboot arm` (it clones and removes a boot environment; it is the first item after the word is given), and the real
`devctl detach` and `attach`, `strix-amdgpu load` and the boot itself.

## The test environment

`testboot arm` clones the safe boot environment (`cloudbsd-base`, property `org.cloudbsd.testboot:role=safe`) into a throwaway one,
stages the payload into the clone and sets a one-shot boot of it. The safe environment is never written. The clone gets:

1. the protection of the kit, unchanged: loader panic tunables (`kern.panic_reboot_wait_time=0`, `debug.debugger_on_panic=0`, `debug.trace_on_panic=1`,
   `kern.powercycle_on_panic=1`), the `init_rc` supervisor that reboots when `/etc/rc` fails, the early dead-man (35 minutes, `reboot -fnq`), and
   `watchdogd` with `--softtimeout-action panic,printf --pretimeout-action panic,printf -s 10 -t 180`, stopped with KILL, so that a hang ends in a panic;
2. the package: the tool, the rc script, the devd rule, the man page, built from `-s CHECKOUT` (the branch under review, `make build` done), the four
   modules built for the running kernel (`strix-amdgpu build`), the pinned firmware (size and sha256 checked), a prebuilt index signed with a key
   made for this arm alone (only its public half travels), all in the payload's data;
3. nothing of the package is installed in the clone when it boots: the boot installs it (`strix-amdgpu --test-device install`, from the data), so the
   boot-time attach of the package's rc script does not exist yet, and the first event is the one of the detach and attach below.

The kit's recorder runs in the test boot, after the dead-man is armed and the card matched, and records every step as a row. It compares what the
payload changed with what `payload.conf` declared (hygiene). The normal system is not touched, and **no knob or setting of the package is set on
it**: before and after, `grep strix_amdgpu /etc/rc.conf /etc/rc.conf.d/* /usr/local/etc/rc.conf.d/*` and `ls /var/db/strix-amdgpu /var/run/strix_amdgpu.boot-done`
show nothing on `cloudbsd-base`.

### What each part covers (the paths)

| Path | Where |
|---|---|
| **boot**: the event that arrives with no boot-done mark | row `hook-before-rc`: detach and attach of the card's vgapci with the mark removed; the hook's line says `rc-done=no`; amdgpu stays unloaded |
| **hook**: devd's attach event after the rc script has ended, driver not loaded | rows `hook-after-rc`, `hook-event-record`, `hook-verify`: the mark is made (a stand-in for the rc script of this boot, which was not installed at boot); the event fetches if needed, verifies and loads |
| **loaded**: the driver already loaded | the kit's `amdgpu-load` step runs `strix-amdgpu load` with the driver loaded (second load, panel judged); row `rc-repair` runs the real rc script (`service strix_amdgpu onestart`) with one firmware file removed |

The first event of a real boot, before the network and the rc script, is the one case this boot cannot make: the clone boots with nothing installed.
It is covered by tests and stays open for a boot of an installed environment.

## Which card carries the console (read on 2026-12-24, check again on the day)

The rows `hook-before-rc` and `hook-after-rc` detach and attach the vgapci of the RX 7600, so it must not be the console or the framebuffer in use. Read now: `kern.console` is
`ttyv0,ttyu0,gdb` (the vt console and the serial line), `/var/run/dmesg.boot` says `VT(efifb): resolution 1024x768` and `Dual Console: Video Primary,
Serial Secondary`, and the three display devices are vgapci0 (the RX 7600, 1002:7480, no driver attached: amdgpu is not loaded), vgapci1 (the NVIDIA card) and vgapci2 (the
BMC's ASPEED VGA, 1a03:2000), whose 16 MB BAR at 0x20000000 is the framebuffer of a 1024x768 firmware console; the RX 7600's BARs start at
0x300000000000. (On 2026-12-15 an HDMI display was connected to the RX 7600 and `VT: Replacing driver "efifb" with new "drmfb"` moved the console to it when amdgpu loaded; that is the end of the test, not the state before it.) So the RX 7600 is neither console nor framebuffer here. On the day, read the same three things (and that `pciconf -lb` still lists
those BARs); if the efifb base is a BAR of the RX 7600, or the console is not as above, the card is not detached: before the arm the two calls of `hook_cycle` in `docs/rx7600-boot/hook-steps.sh` are left out of the kit by hand (the file is
part of the checksummed payload, so `own.sha256` is made again and read out), the two rows are not expected, and the table is read without them. The serial console stays the way back.

## What the boot changes outside the test environment

No file of `cloudbsd-base` changes (the kit proves it with `written@test-start` and a diff at the return), and nothing of the package is set on it. What does
change, and is expected:

- two snapshots on the dataset of `cloudbsd-base`, `@arm-ARMID` and `@test-start-ARMID` (earlier runs left theirs there);
- the shared datasets: `/var/log` (the messages of the test boot), `/var/tmp`, `/var/crash` (a dump after a panic), `/var/db/testboot` (the arm record, the
  results, the ledger) and the copy of the results in `~/work/testboot-results/ARMID`;
- **a verified return destroys old test environments beyond `keep_last`** (the kit's setting, 3 unless the file says otherwise); `bectl list` names the
  oldest environment that would go on the day. A test must not delete anything on the way: the Commands below put `keep_last 20` into the kit's
  `/var/db/testboot/testboot.conf` (`testboot values` shows the setting, 0 to 20, and checks the file) before the dry run and take that line out
  again after the run is read; `bectl list` before and after shows the same environments plus the new one.

## Before arming (the person at the machine)

**Do not arm before the BMC's address and power-cycle command are in the private record of this host and a status query has shown that they work.**

The protection has not been proven in a real boot yet (`docs/protection.md` of the kit, state 2026-12-24): somebody must be able to power cycle the
machine, now and for the whole run.

- [ ] The coordinator has given the word, and both readers of this plan have given their GO.
- [ ] The machine is quiet: no other agent works on it, builds and VMs are stopped, load is below the limit, `sync` has run.
- [ ] `cat KIT/COMMIT` is df30e6246b27ac7a57216c098311c718b9059bad and the checksum lists above are clean (KIT is `$OUT/kit`).
- [ ] `/boot/loader.conf.local` does not exist; `dumpon -l` says `gpt/dump0`; `bectl list` shows `cloudbsd-base` as `NR` and no line with `T`.
- [ ] The package checkout is the pushed tip of agent/strix-gpufw-hook, clean, `make build` done, `make test` passed.
- [ ] The BMC's address and the power-cycle command are in this host's record in the private inventory (put them there first if the record does not hold them), a status query of the BMC has been run and answered, and the record is open. No address or host name goes into this repository.
- [ ] Set `OUT=$HOME/strix-rx7600-boot` first, then run this (a trial fetch left `$OUT/fwroot`; the Commands stop at their own guard while `$OUT/fwroot` or `$OUT/modules` exists; the subshell keeps a stop from closing your shell):

      (
          [ -n "$OUT" ] || { echo "stop: OUT is not set"; exit 1; }
          for n in fwroot modules; do
              [ -e "$OUT/$n" ] || continue
              [ ! -e "$OUT/$n.old" ] || { echo "stop: $OUT/$n.old exists, move it away"; exit 1; }
              mv "$OUT/$n" "$OUT/$n.old" || { echo "stop: mv of $n failed"; exit 1; }
          done
      )
- [ ] Keep the recovery text that `testboot arm` prints at its end: the kit directory has no `docs/`, and that text has the real names.
- [ ] No monitor is needed; if one is connected to the card the panel row can say `lit`.

Commands. Run them as a script (`sh -e plan-commands.sh`, the block up to the `arm` line saved to a file); every guard message ends with `stop:` and what to do. Every `doas`
line needs root, the others do not (`build` and `fetch` write only under `$OUT`):

    OUT=$HOME/strix-rx7600-boot       # the directory the kit was made in
    CHK=/path/to/checkout                          # edit this: the clean, built checkout of the pushed tip
    K=$OUT/kit/tools/testboot
    doas /bin/sh $K check -P strix-protected || { echo "stop: testboot check failed, read it"; exit 1; }   # ten lines, all ok: read all ten before anything else runs
    [ -x "$CHK/build/stage/usr/local/sbin/gpufw" ] || { echo "stop: CHK=$CHK is not the built checkout, set CHK and run again from the top"; exit 1; }
    doas test -f /var/db/testboot/testboot.conf || { echo "stop: the kit has no testboot.conf, ask"; exit 1; }
    ! doas grep -q '^keep_last' /var/db/testboot/testboot.conf || { echo "stop: keep_last is already set in testboot.conf, note its value and ask"; exit 1; }

    [ ! -e "$OUT/modules" ] && [ ! -e "$OUT/fwroot" ] || { echo "stop: $OUT/modules or $OUT/fwroot is left from an earlier run, move it away"; exit 1; }
    mkdir -p $OUT/tmp && TMPDIR=$OUT/tmp $CHK/build/stage/usr/local/sbin/strix-amdgpu --out $OUT/modules build     # the modules for the running kernel, once
    $CHK/build/stage/usr/local/sbin/gpufw --root $OUT/fwroot --id 1002:7480 --fetch-limit stall fetch              # the firmware, once (13 files, checked)
    (cd $OUT && find modules fwroot -type f | sort | xargs sha256 > $OUT/inputs.sha256) && [ -s $OUT/inputs.sha256 ] || { echo "stop: inputs.sha256 was not written or is empty"; exit 1; }   # what the arm will copy
    bectl list > $OUT/bectl-before.txt; bectl list -H | cut -f1 | sort > $OUT/bectl-names-before.txt
    doas sh -c 'printf "\nkeep_last 20\n" >> /var/db/testboot/testboot.conf' && doas /bin/sh $K values     # keep_last 20: nothing is destroyed on the return
    (cd $OUT && find modules fwroot -type f | sort | xargs sha256 | cmp - $OUT/inputs.sha256) || { echo "stop: the inputs changed since the build and the fetch, do not arm"; exit 1; }   # nothing changed since the build and the fetch
    doas /bin/sh $K arm -P strix-protected -s $CHK -D mods=$OUT/modules -D fw=$OUT/fwroot/amdgpu --dry-run   # everything up to the one-shot, then removes what it made
    doas /bin/sh $K arm -P strix-protected -s $CHK -D mods=$OUT/modules -D fw=$OUT/fwroot/amdgpu             # prints the arm id; bectl list shows T on the new BE and NR on cloudbsd-base
    (cd $OUT && find modules fwroot -type f | sort | xargs sha256 | cmp - $OUT/inputs.sha256) || { echo "stop: the inputs changed during the arm: disarm (below), then the Undo"; exit 1; }   # again, after the arm

Note the arm id and the time, read the output of the dry run and of the arm, and check `bectl list` (T on the new environment, NR on `cloudbsd-base`). Only then reboot:

    doas shutdown -r now

`-D name=value` hands the kit a variable of the payload: `mods` is the directory of built modules and `fw` the directory of firmware files; the kit's
`strix` prefetch reads them (`TB_OPT_mods`, `TB_OPT_fw`) and copies the files of a given `fw` directory without checking them: `gpufw` checked them at the fetch (size and sha256), and the install in the test environment checks them again. The dry run and the arm use the same two directories, and
`inputs.sha256` shows they are unchanged between the build and the arm. `--fetch-limit stall` ends a firmware download when it stops moving, and every file
is bounded by its pinned size. A failed `build` or `fetch` prints an error and a non-zero status: run the same line again, and do not arm.

Disarm, when the run is stopped after the arm and before the reboot (`bectl activate cloudbsd-base` does not do this: it leaves the one-shot set, and the
next reboot would still run the test); `ARMID` is the id the arm printed:

    OUT=$HOME/strix-rx7600-boot
    ARMID=ARM-ID-PRINTED-BY-THE-ARM     # edit this: the id the arm printed (testboot status shows it)
    [ "$ARMID" != ARM-ID-PRINTED-BY-THE-ARM ] || { echo "stop: ARMID is not edited"; exit 1; }
    BE=strix-protected-test-$ARMID      # the environment the arm made: bectl list shows it with T
    doas bectl activate -T "$BE" || { echo "stop: bectl activate -T failed, the one-shot is still armed: do not reboot, ask"; exit 1; }
    L=$(bectl list -H) || { echo "stop: could not check bectl list: treat the one-shot as armed, do not reboot, ask"; exit 1; }
    ! printf '%s\n' "$L" | cut -f2 | grep -q T || { echo "stop: a T is still set on an environment (bectl list), do not reboot, ask"; exit 1; }
    doas /bin/sh "$OUT/kit/tools/testboot" clear "$ARMID" --yes || { echo "stop: testboot clear failed, read testboot status"; exit 1; }

Undo, in a new shell after the run is read, and also when the run is stopped or fails at any line from the `keep_last` line on:

    OUT=$HOME/strix-rx7600-boot
    doas sed -i '' '/^keep_last 20$/d' /var/db/testboot/testboot.conf
    doas /bin/sh $OUT/kit/tools/testboot values        # keep_last as before the run (3 unless the file said otherwise)
    bectl list -H | cut -f1 | sort | diff - $OUT/bectl-names-before.txt     # exactly one line added: the new test environment

## What the console shows, how long to wait

The recorder writes to a file, so quiet periods are normal; do not press keys. A normal boot, then a few minutes of driver messages when the
card's driver loads (the step `amdgpu-load`), then an orderly reboot into `cloudbsd-base`. About 10 to 15 minutes from the reboot command to a
login prompt of the safe environment (the firmware alone is about 4 minutes); at most **50 minutes**, then power cycle from the BMC. The timers: the early dead-man reboots 35 minutes after the test system starts when the boot never reaches the recorder; the kit's dead-man, 30
minutes after the recorder armed it (`shutdown -r`, an orderly reboot), covers a hang of the run. Whichever fires, the machine reboots into `cloudbsd-base`
on its own; if it has not come back 50 minutes after the reboot command, power cycle it from the BMC. Before any power cycle look at the console for a crash dump in progress (a progress count of the dump): the margin between the later timer and the 50 minutes is about 4 minutes, and a power cycle during a dump loses it.

## What counts as passed

The kit says two things, and a pass needs both: the payload's verdict and hygiene (nothing undeclared changed, the safe environment was not
written, the outside state is the same). Read them with `testboot results ARMID`. After the boot one of the two readers of this plan reads the evidence against this table, row by row, from
the files of `results/ARMID` (and `kit.sha256`, `own.sha256`); a passed boot on the kit's word alone is not enough. For the payload, these rows, each `pass` or as stated:

| Row | Pass |
|---|---|
| `test-environment`, `panic-tunables`, `early-deadman`, `watchdog`, `dump-device` | all pass |
| `protection` | the kit writes this row only when the protection failed, and it cannot write a pass row (the kit is a fixed revision). Passed means rows `test-environment`, `panic-tunables`, `early-deadman`, `watchdog` and `dump-device` are all there and `pass`, and no `protection` row exists. A `protection` row of any kind, or fewer than those five rows, is a fail |
| `hook-card`, `hook-rule` | the card is found, the installed rule is an `attach` rule |
| `hook-before-rc` | the hook's own line says `rc-done=no`; amdgpu stayed unloaded |
| `hook-after-rc`, `hook-idle`, `hook-event-record` | amdgpu loaded within 300 s of the event, the hook's lock released within 120 s after it; the hook's line says `rc-done=yes`, with vendor 0x1002, device 0x7480 and class 0x030000 |
| `hook-verify` | `gpufw verify` exit 0 (the files are the pinned ones) |
| `loader-conf`, `dcdebugmask`, `tunables-kenv`, `amdgpu-load`, `load-order` | pass (the kit's own checks of the load); for `amdgpu-load` the row must be `pass` and its text must say `strix-amdgpu load rc 0`: a `pass` with any other rc is a failure, read by the person judging the run (the kit passes the row when the module is listed whatever `load` returned, and the kit is a fixed revision) |
| `rc-repair`, `rc-mark`, `rc-no-lock` | read the row `boot-guard` and `boot-guard.txt` first: a guard that exists before `rc-repair` makes the rc script do nothing, so with `boot-guard` `none` or `nodisplay` (guard removed: the expected state with no monitor) `rc-repair` must pass; with `unconfirmed` the rc script does nothing, `rc-repair` fails because of the guard and not the hook, and that is recorded as not evaluated, with the guard text. Then: the removed file is back with its hash, the rc script's attach exited 0, the mark exists, no lock is left |
| `panel` | `lit`, or `unconfirmed`/`nodisplay` with no monitor; **`dark` fails** |
| `ip-errors` | 0 lines (an `*ERROR*` line from an IP block fails) |
| `bars-0x10de`, `bars-0x1002` | the NVIDIA card's BARs unchanged; the AMD card's recorded |

Also required: no panic and no new crash dump from this boot (`ls -l /var/crash/info.last` has the same target as before the boot; if a dump
is there anyway, read its messages with `doas dd if=/var/crash/vmcore.last bs=1m count=4 | $OUT/kit/tools/vmcore-msgbuf`, and a panic is a finding), the return to `cloudbsd-base` verified by the kit (`testboot results` shows the
verify), and no `*ERROR*` or firmware refusal in `dmesg-amdgpu.txt`. A `fail` or `running` last row, a missing row, a hygiene finding or a return
that needed the BMC is not a pass. A stopped boot is a finding: nothing is retried by the kit; a second attempt needs a reader of the findings.

## Rollback

Everything below is automatic or one command; the safe environment `cloudbsd-base` is never written.

- A one-shot boot falls back by itself: the next boot is `cloudbsd-base` again.
- A hang is ended by the protection (the loader's panic tunables, the supervisor, the early dead-man, the software watchdog) and by the kit's dead-man
  (30 minutes), each into `cloudbsd-base`.
- After the test boot (finished, hung or failed; none of these steps disarms an armed one-shot, so an armed machine is disarmed as above first), by hand, in this order: `bectl activate cloudbsd-base` and `shutdown -r now`; the loader menu (key 8) picks any boot environment; the BMC power
  cycle; `docs/recovery.md` of the testboot repository (at the kit's commit df30e62) has the console steps (the arm prints the same text with the real names; keep it); `testboot status` shows what the kit thinks is pending.
- After the boot: `bectl list` shows `cloudbsd-base` as `NR` and the test environment neither active nor running, `sysctl kern.bootfile` is the
  normal kernel, and the normal system has no strix files or settings (the grep above). The kit's verifier removes old test environments beyond
  `keep_last`; a finished run's results are under `results/ARMID` in the kit's state directory `/var/db/testboot/results/ARMID` (mode 0700, root) and as a copy in `~/work/testboot-results/ARMID`, readable
  without root; after a panic or a hang there is no copy-out and the rows are read as root from the state directory.
- Copy the rows and the files of the results into the status page, post them as comments on #2610 and #2611, and keep the checksum lists with them.

## Stop rule

Any unticked box above stops the run: nothing is armed. A dry run that fails stops the run. After the arm nothing is changed by hand until the
machine is back; if it is not back after 50 minutes, power cycle it and read the results before anything else is tried.
