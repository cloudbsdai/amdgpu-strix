# One protected test boot on an RX 9060 XT

This is the caller's first-load plan for the amd64 host with PCI ID
`1002:7590` and 16 GB of VRAM. The [RX 7600 plan] is the model for the
one-shot boot environment, the recorder and the recovery paths.

[RX 7600 plan]: test-boot-rx7600.md

## Before arming

1. Obtain the operator's GO. Identify the card and its vgapci address with
   `pciconf -lv`. Record the PCI revision, subsystem IDs, BARs and the console
   GPU. Connect a known-good HDMI or DP screen to the RX 9060 XT. Confirm from
   `kldstat` and the loader and rc settings that the driver is absent and
   cannot load during preparation or on the safe environment.
2. Record kernel architecture, `uname -K`, kernel ident and bootfile. Build or
   select the signed modules for that exact kernel. Check their dependency
   order (dmabuf, drm, ttm, amdgpu), kernel exports and the DCN 4.0.1/DML2.1
   scan on the candidate objects. Review the display and PSP gaps in the
   [Navi 44 delta](navi44-delta.md) before approving the candidate.
3. Prepare the release tree and an offline firmware spool. Use the generated
   gpufw manifest with the attach hook and verify its resolution as
   `1002:7590` before arming. Verify the spool with
   `gpufw --id 1002:7590 --root "$FWROOT" verify --dry-run --json`, with
   the candidate manifest selected and the files under `$FWROOT/amdgpu`.
   Run the release's `install.sh` with `STRIX_URL` pointing at the local
   release directory and `STRIX_FW_URL="file://$FWROOT/amdgpu/@NAME@"`
   pointing at the verified spool. Run the dry run without `--test-device`
   (exit 3 and a flag hint), then with it (exit 0, Navi 44, verified firmware
   and a first-light loader mask of `0xc10`). Keep the outputs. Require the final installed-tree
   `strix-amdgpu --test-device load --dry-run` check immediately before
   the one load in the clone.
4. Start from the protected testboot kit pinned in the RX 7600 plan
   (`df30e6246b27ac7a57216c098311c718b9059bad`). Review a dedicated Navi 44
   payload before use. The RX 7600 hook helper selects `0x7480` and is unsuitable
   for this device. Set the candidate's selector to `0x7590`, declare its
   installed paths and firmware from the generated manifest, and use one load
   trigger, with no detach/reattach step. Check the kit and payload hashes.
5. Confirm a healthy safe boot environment marked `NR`, no pending one-shot
   environment, a clean testboot precheck, usable serial console, a configured
   dump device and working out-of-band power control. Confirm the clone will
   have the panic reboot settings, early rc supervisor and watchdog before GPU
   activity. Keep the real safe environment name, the arm ID and the recovery
   instructions printed by the kit. Keep BMC credentials in the private host
   record. With the reviewed payload, the built checkout and the two staging
   directories selected, run the following in order. Check the output of each
   command before continuing.

   ```sh
   doas sh "$KIT/tools/testboot" check -P "$PAYLOAD"
   doas sh "$KIT/tools/testboot" arm -P "$PAYLOAD" -s "$CHECKOUT" \
       -D "mods=$MODULES" -D "fw=$FWROOT/amdgpu" --dry-run
   doas sh "$KIT/tools/testboot" arm -P "$PAYLOAD" -s "$CHECKOUT" \
       -D "mods=$MODULES" -D "fw=$FWROOT/amdgpu"
   ```

   Check that only the trial clone has the `T` flag and that the safe
   environment is still `NR`. The caller then starts the one-shot reboot
   with the serial console open.

## In the clone and after return

6. Start the recorder and run the protection checks before enabling any load
   path. Record the initial boot environment, full PCI inventory, BARs,
   `kldstat`, dump target, message buffer and the boot-guard state. Install
   the candidate into the clone with `--test-device` and the firmware URL
   pointing at the staged spool, and verify the firmware again through gpufw
   on the clone. Keep automatic GPU attach disabled until the protected test
   step.

   The first-light mask must be in force before the module loads, or the
   driver loads with its defaults while everything looks ready. A line in
   `/boot/loader.conf.d/strix-amdgpu.conf` is read only at boot, so stage that
   file in the trial boot environment before the trial boot (the payload
   declares it), never after the boot. Right before the load, read the value
   back from the running kernel and compare it:

   ```sh
   test "$(kenv -q compat.linuxkpi.amdgpu_dcdebugmask)" = 0xc10
   ```

   If the value differs or is unset, stop: do not load, leave the clone
   through the safe path of step 8 and fix the staging. Set it by hand with
   `kenv` only when the operator approves, and read it back again. The
   `strix-amdgpu load` command makes the same comparison for every knob of
   the install's loader file and refuses with exit 3 before any `kldload`
   when one differs. Start the one load through
   `strix-amdgpu --test-device load` after the dry run passes.
7. Record the load exit status and module order, firmware and IP-discovery
   messages (GC, SDMA, PSP, SMU, DCN, VCN/JPEG, MES and IMU where logged),
   VRAM size, BARs, connector status and modeset, boot guard and any panic,
   new dump, timeout or IP error. Keep the full message buffer and the kit's
   rows. A pass requires an exit of zero, an attached device with usable VRAM consistent with
   the 16 GB board and a driven connected display, and no new panic, firmware refusal or
   IP error. Record headless or unconfirmed display evidence separately. Video
   decode, compute, suspend and reload are later tests.
8. Let the recorder save results and request return to the safe environment.
   The one-shot activation is consumed by the boot. The protected kit's
   35-minute early dead-man covers a stall before the recorder and its
   30-minute recorder dead-man covers a stall after it starts. The watchdog
   and panic reboot cover kernel failures. If those protections fail, inspect
   the serial console for an active dump before using the operator's BMC
   fallback. If the one-shot is still pending before the first boot, use the
   kit's disarm instructions and confirm the temporary activation cleared.
9. From the safe environment, confirm it is `NR`, the experimental clone is
   inactive, the normal kernel booted, and the safe environment's loader,
   service and firmware state matches the pre-run record. Review
   `testboot results ARMID` and the hygiene verdict. A failed, missing or
   incomplete recorder row, a recovery that needed the BMC or a changed safe
   environment requires operator review before another attempt.

## What the first load on a card showed

One real RX 9060 XT (1002:7590) was loaded with this plan's first-light mask
(`0xc10`, read back from the kernel environment before the load) and the
verified firmware set:

- The driver attaches: `[drm] Initialized amdgpu 3.61.0 for drmn0 on minor 0`,
  with the IP discovery lines, and a Vulkan loader lists the card through the
  Mesa radv driver as a discrete GPU. A 60-second soak with the driver loaded
  added no new message beyond the non-fatal `Unable to set WC memtype for the
  aperture base`.
- No connector was listed and no mode was set: the driver prints `Cannot find
  any crtc or sizes`, no `/dev/fb*` exists and the console stays on the
  firmware's frame buffer. A pass for the display (step 7) is therefore not met
  yet; record it as unconfirmed, not as a pass.
- **Do not `kldunload amdgpu`.** Unloading the driver reset the machine within
  seconds, with no panic text and no dump. Leave a loaded run by rebooting
  (`reboot -q` with the driver loaded came back normally). Remove every
  unload from the recorder's steps and from any cleanup trap of the payload.
- A watchdog that is proven to reset the host (stop petting it on purpose in a
  boot before the load) is what recovered the machine; check that proof first.
