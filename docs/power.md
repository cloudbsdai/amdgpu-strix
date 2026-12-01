# Power-save design and test matrix

This document designs every power-save mode of the Strix Point package before first light, and lists how each one
is tested. It builds on [plan.md](plan.md): section 5 (APU specifics: backlight, IPS, PSR and Panel Replay, USB4
and DP alt mode, s2idle), section 6 (the iGPU/dGPU seam) and section 8a (knobs and accepted values). Those parts are
not repeated here.

Evidence tags: **[resolved]** means the claim is backed by the file and line shown; **UNVERIFIED** means it is an
expectation, a public report or an inference that a kit step must prove. Paths without a prefix are relative to
`drivers/gpu/drm/amd/` in the pinned drm-kmod tree (all files cited carry the MIT licence header). Paths starting
`sys/` are the FreeBSD source tree. "The arm64 test host" has two GPUs, an RX 7600 (GC 11.0.2, DCN 3.2.1, a
discrete card) and an NVIDIA RTX 5060 Ti. "The laptop" is the Framework Laptop 16 with the Ryzen AI 9 HX 370
(Radeon 890M, GC 11.5.0) and the RTX 5070 module. "The GPU manager design" is the design of the gpu-smi tool
family (gpu-smi(8), gputop(1), the gpusmid(8) daemon, libgpusmi(3)); it is cited by name only.

## Terms

- First light: the first boot where the amdgpu module loads on the laptop ([plan.md](plan.md), work packages B1 and C4).
- The kit: the live-image test kit and its JSONL recorder (plan section 7; the recorder is called gpukit in plan section 8a). One thing.
- GFXOFF: graphics engine power-off while idle. BACO: bus-alone chip-off (a discrete card powers its core down, leaving the bus). BOCO: bus-off chip-off through ACPI power resources. PR3: the ACPI `_PR3` power resource that lets a device go to D3cold.
- IPS: display idle power states. PSR: panel self refresh. ABM: adaptive backlight management. DPM: dynamic power management. DPG: dynamic power gating. SMU: the on-chip power management unit. DPIA: the display-port-over-USB4 adapter in the display core.
- plan 8a and C3-C6: [plan.md](plan.md) sections 8a and the work packages C3 to C6.

## 1. Findings that shape the design

1. **Runtime power management does nothing on FreeBSD.** Every `pm_runtime_*` call is a stub:
   `sys/compat/linuxkpi/common/include/linux/pm_runtime.h:28-171` (`pm_runtime_get_sync` returns 0 or 1 and does
   nothing, `:132-140`; `pm_runtime_resume` logs "TODO", `:125-129`). amdgpu's runtime-idle and BACO entry therefore
   never trigger by themselves. Nothing here changes the APU, which has none anyway; it matters for the RX 7600
   (row P14) and for the dGPU on the laptop.
2. **The FreeBSD side of "can this GPU power off through ACPI" is a TODO.** `amdgpu_device.c:2716-2724` sets
   `has_pr3 = false` on FreeBSD (the Linux branch asks `pci_pr3_present` on the root port). `amdgpu_device_supports_boco`
   (`amdgpu_device.c:348-355`) is therefore false, so smart shift (`:459-461`, needs BOCO) is off, and only BACO can
   be the dGPU runtime mode (`:368-373`, `:383-406`). `_PR3` appears in `sys/dev/acpica/acpi_powerres.c` only; no
   PCI-level consumer was found ([resolved] by a search of `sys/dev/acpica`, `sys/dev/pci`, `sys/x86`, that returned that one file).
3. **No hwmon on FreeBSD.** The hwmon device (temperature, fan, power, power cap) is registered only under
   `#ifdef __linux__` (`pm/amdgpu_pm.c:4521-4533`), and `sys/compat/linuxkpi/dummy/include/linux/hwmon.h` is a dummy
   header. Only the sysfs attribute set (`pm/amdgpu_pm.c:2407-2443`) survives, bridged to sysctl by
   `sys/compat/linuxkpi/common/include/linux/sysfs.h:182-190` (`sysfs_create_file` adds a string sysctl
   under the kobject). So thermal, fan and power-cap readouts need a bridge (section 8, manager work).
4. **GFXOFF counters are debugfs only.** `amdgpu/amdgpu_debugfs.c:1631-1634` lists `amdgpu_gfxoff`,
   `amdgpu_gfxoff_status`, `amdgpu_gfxoff_count`, `amdgpu_gfxoff_residency`; there is no sysfs attribute for them
   (`pm/amdgpu_pm.c:2407-2443`). The GPU manager design records lindebugfs as mounted but empty, and
   `debugfs_create_file` is declared at `sys/compat/linuxkpi/common/include/linux/debugfs.h:60` with no definition found
   in `sys/compat/linuxkpi` (UNVERIFIED whether it is backed). The "entry and exit counters" asked for GFXOFF are
   therefore unobservable today; row P01 depends on a bridge.
5. **A suspend can silently do nothing.** `amdgpu_pmops_suspend` (`amdgpu/amdgpu_drv.c:2636-2647`) returns 0 without
   suspending the device when the sleep target is neither s0ix nor S3. For an APU, s0ix needs
   `pm_suspend_target_state == PM_SUSPEND_TO_IDLE` (`amdgpu/amdgpu_acpi.c:1514-1518`) and S3 needs `PM_SUSPEND_MEM`
   (`:1501-1505`); linuxkpi sets them from the sleep type event (`sys/compat/linuxkpi/common/src/linux_acpi.c:120-150`),
   and prints "not yet supported" for any other type. A stale value leaves the iGPU running through sleep. For a
   dGPU the S3 flow is always taken (`:1501-1504`), so the RX 7600 never hits this case, and it cannot prove it.
6. **AC and battery reach the driver only as a coarse flag.** `power_supply_is_system_supplied()` is
   `power_profile_get_state() == POWER_PROFILE_PERFORMANCE`
   (`sys/compat/linuxkpi/common/include/linux/power_supply.h:36-40`), set from the ACPI AC adapter by
   `sys/dev/acpica/acpi_acad.c:111` and defaulting to performance (`sys/kern/subr_power.c:263`). amdgpu reads it in
   `pm/amdgpu_dpm.c:455-470` (`amdgpu_pm_acpi_event_handler`) and logs it in `amdgpu/amdgpu_acpi.c:1222-1232`.
   UNVERIFIED: that FreeBSD ever calls `amdgpu_pm_acpi_event_handler` on an AC change. The design therefore does not
   rely on it (section 5).
7. **ASPM is invisible to amdgpu.** `pcie_aspm_enabled()` always returns false and `pci_disable_link_state` returns
   an error (`sys/compat/linuxkpi/common/include/linux/pci.h:704-716, 1278-1284`). amdgpu's own ASPM decision
   (`amdgpu/amdgpu_device.c:1876-1900`) returns false for an APU before looking at the link. Link ASPM is controlled by
   FreeBSD `pci(4)` (`hw.pci.enable_aspm`, read-only tunable, `sys/dev/pci/pci.c:430-434`).

## 2. The matrix

Legend. Laptop: the laptop covers the row (Y/N). Desktop: the row matters on an APU desktop or mini PC (Y/N).
Host: testable on the arm64 test host (**RX** = RX 7600 only, **both** = arm64 host (both GPUs), N = no). Default
columns: "First light" is the value the first-light profile sets, "Target" is the shipped default after the row's kit
step passes. Tunables are loader tunables `compat.linuxkpi.amdgpu_<name>` (plan section 8a). Kit step ids `pw-NN` are
steps in the self-recording test kit; each records JSONL (section 7).

| ID | Feature | amdgpu mechanism (file:line) | Tunable (bit) | FreeBSD dependency (file:line) | First light | Target | Laptop | Desktop | Host | How to observe | Kit step |
|---|---|---|---|---|---|---|---|---|---|---|---|
| P01 | GFXOFF | `amdgpu/amdgpu_gfx.c:803-850` (100 ms delay `:38`, gated by `PP_GFXOFF_MASK` `:807`; gated immediately when entering s0ix, same function); gfx_v11 callers `amdgpu/gfx_v11_0.c:4972-4980, 5457-5470` | `ppfeaturemask` bit 0x8000 (`include/amd_shared.h:227`); driver default `0xfff7bfff` has it set (`amdgpu/amdgpu_drv.c:197`) | counters via debugfs (`amdgpu/amdgpu_debugfs.c:1631-1634`); `debugfs_create_file` has no found definition (`linux/debugfs.h:60`) | driver default (on) | on, entry count rising at idle | Y | Y | RX (GC 11.0.2 uses the same file and path; Strix GC 11.5.0 gfx_v11 is the same file) | debugfs counters if bridged (UNVERIFIED), else `power_dpm` readouts and measured idle watts | pw-01 |
| P02 | GFX power gating (GFX_PG) and GFX clock gating | `amdgpu/soc21.c:696-721` (GC 11.5.0 sets `GFX_PG` and CGCG, CGLS, MGCG, FGCG, 3D_CGCG/CGLS, PERF_CLK); masks applied `amdgpu/amdgpu_device.c:2791-2792` | `pg_mask` bit 0 (`include/amd_shared.h:161`); `cg_mask` bits 0, 2, 3, 20, 21, 31 (`:126-157`); defaults all ones (`amdgpu/amdgpu_drv.c:176-177`) | none beyond module parameters (`amdgpu_drv.c:556-565`) | driver default | driver default | Y | Y | RX for CG (soc21 GC 11.0.2 flags differ, UNVERIFIED) | read-back of the tunables; hang detector; idle watts | pw-02 |
| P03 | SDMA gating | no SDMA gating flags are set for GC 11.5.0 in `amdgpu/soc21.c:696-721` ([resolved]: the list has no `SDMA_MGCG`, `SDMA_LS` or `AMD_PG_SUPPORT_SDMA`); whether `sdma_v6_x` gates by itself is UNVERIFIED | `cg_mask` bits 10, 11; `pg_mask` bit 8 (`amd_shared.h:136-137, 169`) | none | driver default | driver default | Y | Y | RX (SDMA 6.0.2) | `dmesg` IP block lines; idle watts | pw-03 |
| P04 | VCN (video) gating and DPG | idle work `amdgpu/amdgpu_vcn.c:377`; gate calls `:411, :437`; flags `VCN`, `VCN_DPG`, `VCN_MGCG` at `amdgpu/soc21.c:696-721`; busy `pm/amdgpu_pm.c:2440` | `pg_mask` bits 14, 15 (`amd_shared.h:175-176`); `cg_mask` bit 24 (`:150`) | none | driver default | driver default | Y | Y | RX (VCN 4.0.4, Strix is 4.0.5, `amdgpu/vcn_v4_0_5.c`) | `vcn_busy_percent` sysctl; VAAPI decode run then idle watts | pw-04 |
| P05 | JPEG gating | idle work `amdgpu/amdgpu_jpeg.c:33, 41, 95`; flags `JPEG`, `JPEG_DPG`, `JPEG_MGCG` at `amdgpu/soc21.c:696-721` | `pg_mask` bits 17, 19 (`amd_shared.h:178, 180`); `cg_mask` bit 30 (`:156`) | none | driver default | driver default | Y | Y | RX (JPEG 4.0.x, same family, UNVERIFIED) | JPEG decode run then idle watts | pw-05 |
| P06 | VPE gating | 1000 ms idle work `amdgpu/amdgpu_vpe.c:38, 344-361`; gate `:357, :434, :458` | no `pg_mask` bit is set for VPE in `soc21.c:696-721` (gating is by software idle work, not a mask bit) | none | driver default | driver default | Y | Y | N (the RX 7600 has no VPE; VPE 6.1 is Strix) | dmesg; idle watts | pw-06 |
| P07 | DPM levels and profiles, AC vs battery | `pm/amdgpu_pm.c:302-345` (`power_dpm_force_performance_level`: `low`, `high`, `auto`, `manual`, `profile_exit`, `profile_standard`, `profile_min_sclk`, `profile_min_mclk`, `profile_peak`, `perf_determinism`); `:1452` (`pp_power_profile_mode`; profile ids 0x1 FULLSCREEN3D .. 0x7 WINDOW3D, `include/kgd_pp_interface.h:166-172`); `pp_dpm_*` `:1123-1130, 2413-2431`; APU SMU 14.0.0 `pm/swsmu/smu14/smu_v14_0_0_ppt.c:1644` | `dpm` param {-1, 0, 1} (`amdgpu/amdgpu_drv.c:393`); `ppfeaturemask` SCLK/MCLK/SOCCLK/DCEFCLK DPM bits 0x1, 0x2, 0x1000, 0x2000 (`amd_shared.h:212-213, 224-225`) | sysfs attributes appear as sysctl `sys.device.drmnN.*` (`linux/sysfs.h:182-190`; name pattern per the manager design); AC state `hw.acpi.acline` (`sys/dev/acpica/acpi_acad.c:172`) | `auto`, profile default | AC: `auto`; battery: `auto` plus power-saving profile (policy, section 5) | Y | Y (no battery: AC only) | RX (SMU 13.0.7 differs from 14.0.0) | `power_dpm_force_performance_level`, `pp_power_profile_mode`, `pp_dpm_sclk` sysctls; write path through the bridge is UNVERIFIED | pw-07 |
| P08 | Platform profile and AMD PMF | amdgpu side: ATCS power shift `amdgpu/amdgpu_acpi.c:807`, PCIe performance request `:742`; smart shift gate `amdgpu/amdgpu_device.c:459-461` (false on FreeBSD, finding 2) | none | no FreeBSD driver for the AMD platform management framework device was found: no match for `AMDI0102`, `AMDI0105`, `amdpmf` in the FreeBSD source tree ([resolved] by search). Loss: firmware-side platform profile switching (low-power, balanced, performance) and its slider; what exactly the Linux driver does is not read here (UNVERIFIED) | n/a | replaced by manager policy (section 5) | Y | N | N | none; record the ACPI device presence from `acpidump` in the kit | pw-08 |
| P09 | Display off, DPMS, blanking | connector DPMS starts OFF `display/amdgpu_dm/amdgpu_dm.c:8282`; DC power state in `dm_suspend` `:3046`, `dm_resume` `:3235` | none (compositor or `vt` policy) | fbdev and KMS DPMS property through drm core; consoles `vt(4)` blank policy UNVERIFIED | panel on, no blanking | blank after idle by compositor policy | Y | Y | both (DC atomic DPMS is generic; RX 7600 drives a monitor) | `drm_info` connector DPMS property; backlight; power draw | pw-09 |
| P10 | IPS (idle power states, DCN 3.5) | default mode for DCN 3.5.0 and 3.5.1 `display/amdgpu_dm/amdgpu_dm.c:1896-1910`; mask handling `:2028-2032`; older DCN gets `DMUB_IPS_DISABLE_ALL` (`:1907-1909`) | `dcdebugmask` bits 0x800 `DC_DISABLE_IPS`, 0x1000 `_DYNAMIC`, 0x2000 `DC_DISABLE_IPS2_DYNAMIC` (`include/amd_shared.h:322, 328, 334`) | none | off (0x800, see plan 5) | default mode, or 0x2000 if IPS2 hangs | Y | Y | N (DCN 3.2.1 has no IPS, `amdgpu_dm.c:1907-1909`) | dmesg; hang detector; panel-on idle watts | pw-10 |
| P11 | PSR, PSR-SU, Panel Replay | enabled only if not masked `display/amdgpu_dm/amdgpu_dm.c:5077-5109`; files `amdgpu_dm_psr.c`, `amdgpu_dm_replay.c` | `dcdebugmask` 0x10 `DC_DISABLE_PSR`, 0x200 `_PSR_SU`, 0x400 `DC_DISABLE_REPLAY` (`amd_shared.h:281, 308, 313`); `dcfeaturemask` PSR and Replay bits (`amdgpu_dm.c:5092, 5109`) | none | off (0xc10 with IPS, see plan 8a) | per-panel decision from the kit (plan C4) | Y | N (needs an eDP panel; UNVERIFIED for desktop monitors) | N | `drm_info`; `dmesg`; panel-on static-screen watts | pw-11 |
| P12 | ABM (adaptive backlight) | per-connector `abm_level` property `display/amdgpu_dm/amdgpu_dm.c:7060-7086`; module level applied `:7110, :7203-7206` (a level of 0 or less disables) | `abmlevel` {-1 auto, 0 off, 1-4} (`amdgpu/amdgpu_drv.c:933-935`); default -1, which leaves ABM off until userspace sets the property | `backlight(9)` provider (plan 5) | -1 (off) | -1 on AC, level chosen by policy on battery | Y | N | N | `drm_info` property; `backlight(8)`; watts at a fixed content | pw-12 |
| P13 | ASPM | module `aspm` {-1, 0, 1} `amdgpu/amdgpu_drv.c:410-411`; decision `amdgpu/amdgpu_device.c:1876-1900` (APU returns false) | `aspm` | `pcie_aspm_enabled` is always false, `pci_disable_link_state` errors (`linux/pci.h:704-716, 1278-1284`); link ASPM from `hw.pci.enable_aspm` (`sys/dev/pci/pci.c:430-434`) and its per-device capability | -1 | -1; verify link state with `pciconf -lbc` | Y (dGPU slot) | Y | both (RX 7600 slot and 5060 Ti slot) | `pciconf -lc` link control; idle watts of the dGPU | pw-13 |
| P14 | Runtime PM (APU: none; RX 7600: BACO) | mode choice `amdgpu/amdgpu_device.c:383-406`; BACO support `:368-373`; module `runpm` `amdgpu/amdgpu_drv.c:420-421`, default -1 (`:160`); resize quirk `:1572-1576` | `runpm` {-2, -1, 0, 1, 2} | `pm_runtime_*` are stubs (`linux/pm_runtime.h:28-171`), so no autosuspend ever runs | 0 on APU (plan 8a); RX 7600: -1 recorded, expected no effect | decision after pw-14: native idle-down under policy (section 5) if the stub result is confirmed | N (APU) | N (APU) | RX | idle watts with `runpm` -1 vs 0 on the RX 7600: equal confirms the stub | pw-14 |
| P15 | s2idle on the laptop | `amdgpu/amdgpu_acpi.c:1514-1518`; flow `amdgpu/amdgpu_drv.c:2636-2647`; in_s0ix paths `amdgpu/amdgpu_device.c:3196, 3233, 3610, 3641-3648, 5043, 5090, 5107`; no VRAM eviction on APU `:4924` | none (plan 5) | event order `sys/compat/linuxkpi/common/src/linux_acpi.c:120-150`; `kern.power.suspend` (`sys/kern/subr_power.c:171-180`) | s2idle with first-light profile | default profile, N consecutive cycles | Y | Y (APU desktops that offer modern standby) | N (dGPU always takes the S3 flow, finding 5) | pm_suspend_target_state and in_s0ix logged at suspend entry; residency counters when exposed (UNVERIFIED) | pw-15 |
| P16 | S3 on the RX 7600 | `amdgpu/amdgpu_acpi.c:1501-1505` (non-APU always S3); `amdgpu/amdgpu_device.c:5014-5041` | none | `POWER_STYPE_FW_SUSPEND` mapped to `PM_SUSPEND_MEM` (`linux_acpi.c:127-131`) | `kern.power.suspend` = S3 name | N cycles, panel and compute back | N (the laptop offers s2idle only, plan 5) | Y (boards with S3) | RX (and both: 5060 Ti resumes too) | kit log of suspend entry flags; display restored; a compute job after resume | pw-16 |
| P17 | Lid | none in amdgpu | `hw.acpi.lid_switch_state` (`sys/dev/acpica/acpi.c:771`; default sleep type unknown `:686`) | `sys/dev/acpica/acpi_lid.c:241-243` invokes the sleep or wake handlers | policy unset | lid close = s2idle, lid open = wake, clamshell with external display = stay awake (policy) | Y | N | N | sysctl read-back; devd events; panel state after open | pw-17 |
| P18 | Hotplug across sleep | `dm_suspend` `display/amdgpu_dm/amdgpu_dm.c:3046`, `dm_resume` `:3235`; HPD handlers `:244-245, :816-818` | none | none | n/a | connector set re-detected after resume, no stale mode | Y (display through an expansion card, if no host software is needed, plan 5) | Y | both (RX 7600 DP or HDMI: unplug in sleep, replug in sleep) | `drm_info` before, during, after | pw-18 |
| P19 | USB4 and DP alt mode across sleep | DPIA in DC (plan 5) | none | `thunderbolt(4)`: amd64 only (`sys/conf/files.amd64:390-393`), commented out of GENERIC because it "breaks suspend/resume" (`sys/amd64/conf/GENERIC:346-348`); no Type-C or PD driver | observe only | per plan C6 | Y | Y (boards with USB-C display) | N (arm64 has no thunderbolt(4)) | as plan C6 | pw-19 |
| P20 | Hybrid seam: dGPU in D3cold through `_PR3` | amdgpu is the iGPU here and does not manage the dGPU; `has_pr3` for an amdgpu dGPU is a TODO on FreeBSD (`amdgpu/amdgpu_device.c:2716-2724`) | n/a | `_PR3` power resource support in `sys/dev/acpica/acpi_powerres.c` only (finding 2); the NVIDIA driver is native and has no LinuxKPI | NVIDIA module powered, panel on 890M | dGPU in D3cold while idle, woken on demand, no wake storm | Y | N (a desktop slot probably has no `_PR3`, UNVERIFIED) | **laptop only for D3cold**; see P20a-P20e | see below | pw-20 |
| P21 | Thermal and fan | sensors `pm/amdgpu_pm.c:1519, 4655, 4676`; hwmon only under `__linux__` (`:4521-4533`); `AMDGPU_INFO_SENSOR` ioctl `amdgpu/amdgpu_kms.c:1057` | none | `hw.acpi.thermal.tzN` (`sys/dev/acpica/acpi_thermal.c`) for ACPI zones; laptop fans are EC-controlled (UNVERIFIED) | observe | no throttle under sustained load for a documented time at a documented ambient; idle fan state recorded | Y | Y | both (RX 7600 temperature through the ioctl; 5060 Ti by its driver) | `AMDGPU_INFO_SENSOR` temperature and power; `sysctl hw.acpi.thermal`; throttle events in dmesg | pw-21 |

The hybrid seam rows on the arm64 test host (it has both GPUs, so these are partly testable before the laptop):

| ID | Case | Value | Host | How to observe | Kit step |
|---|---|---|---|---|---|
| P20a | `_PR3` D3cold of the NVIDIA card | **laptop-only**: on a desktop slot `_PR3` is probably absent (UNVERIFIED; the kit records whether the slot's ACPI node has `_PR3` from `acpidump`) | N | on the host, show instead the lowest idle state: NVIDIA idle P-state and power draw from the NVIDIA driver's own readout, plus the PCI power state from `pciconf -lc` | pw-20a |
| P20b | Both drivers loaded, the RX 7600 drives the display, the 5060 Ti idles in its lowest state | the matrix proves the two drivers coexist and the idle state is reached | arm64 host (both GPUs) | the driver's P-state and watts readout; `pciconf`; no display connector on the NVIDIA card | pw-20b |
| P20c | Render or compute offload to the NVIDIA card, then back to idle | idle state is re-entered after the job; time to return is recorded | arm64 host (both GPUs) | P-state and watts before, during, after a job | pw-20c |
| P20d | No wake storms | interrupt and event counts stay flat at idle | arm64 host (both GPUs) | `vmstat -i` deltas over a fixed idle window, `devd` event count, ACPI GPE counters if exposed (UNVERIFIED) | pw-20d |
| P20e | Suspend and resume with both cards | both resume; neither blocks the other (plan 6) | arm64 host (both GPUs) | kit log of both devices' resume status; a compute job on each after resume | pw-20e |

Rows that need a bridge before they can be observed: P01 (GFXOFF counters, finding 4), P21 (hwmon, finding 3), P07 (the
write path through the sysctl bridge is unverified).

## 3. Laptop covers desktop

What the laptop proves for APU desktops and mini PCs of the same family (GC 11.5.x, DCN 3.5.x, SMU 14.0.0):
- GFXOFF, GFX, VCN, JPEG and VPE gating (P01-P06): same IP blocks, no panel dependency.
- DPM levels and profiles (P07) with the AC flag forced to performance (a desktop is always on AC).
- IPS (P10): a desktop uses the same DCN 3.5 display engine with an external monitor, so the laptop result carries
  over, but the panel being eDP can hide external-link issues (see below).
- s2idle (P15): the APU path is the same.
- ASPM (P13) for a dGPU in a slot, using the laptop's RTX 5070 module link.
- Thermal behaviour of the SoC (P21), at the laptop's power limits only.

What only a desktop would show:
- Multi-monitor on DP outputs, DSC and MST, and hotplug on external DP and HDMI (P18) on more than one connector.
- S3 on desktop boards that offer it (P16); the laptop has none.
- A discrete AMD card beside the APU (a second amdgpu instance), including `runpm` and BACO (P14) with a card that
  supports it, which the RX 7600 shows on the arm64 test host for the discrete case.
- Idle with no battery and no lid, and a fan under a different thermal envelope (P21).
- Slot-based `_PR3` presence for a dGPU (P20a), which is expected absent.
- Wake sources specific to desktops (keyboard, network wake) with s2idle (P15).

What neither proves: PSR and Panel Replay on a desktop (needs an eDP panel; P11), and ABM (P12), both laptop-only.

## 4. Sysctls we expose

Knobs owned by this package or by the manager follow plan 8a: strictly validated, never clamped, and each knob has a
`<knob>_values` listing of what it accepts. Knobs owned by upstream amdgpu are plain loader tunables; the kit validates
them against the table before writing `loader.conf` and reads each back with `sysctl compat.linuxkpi.<name>`. Writes
to `sys.device.drmnN.*` go through the manager (section 5), which validates against the same tables.

| Knob | Owner | Accepted values | `_values` listing | First light | Target |
|---|---|---|---|---|---|
| `compat.linuxkpi.amdgpu_ppfeaturemask` (uint) | upstream | bitmask of `PP_FEATURE_MASK` (`include/amd_shared.h:212-231`); bits we set: 0x8000 GFXOFF; unnamed bits refused | `amdgpu_ppfeaturemask_values` lists the named bits | driver default `0xfff7bfff` | same |
| `compat.linuxkpi.amdgpu_pg_mask` (uint) | upstream | bitmask of `AMD_PG_SUPPORT_*` (`amd_shared.h:161-180`) | `amdgpu_pg_mask_values` | all ones (driver default) | same |
| `compat.linuxkpi.amdgpu_cg_mask` (ullong) | upstream | bitmask of `AMD_CG_SUPPORT_*` (`amd_shared.h:126-159`) | `amdgpu_cg_mask_values` | all ones | same |
| `compat.linuxkpi.amdgpu_abmlevel` (int) | upstream | {-1, 0, 1, 2, 3, 4} (`amdgpu_drv.c:933-935`) | `amdgpu_abmlevel_values` | -1 | -1 |
| `compat.linuxkpi.amdgpu_dcdebugmask`, `amdgpu_aspm`, `amdgpu_runpm`, `amdgpu_dpm` | upstream | see plan 8a | see plan 8a | see plan 8a | see plan 8a |
| `sys.device.drmnN.power_dpm_force_performance_level` (string) | upstream, set through the manager | {auto, low, high, manual, profile_standard, profile_min_sclk, profile_min_mclk, profile_peak, profile_exit, perf_determinism} (`pm/amdgpu_pm.c:302-345`); the driver matches by prefix, so the manager sends exact words only | `power_dpm_force_performance_level_values` is provided by the manager from this set | auto | auto |
| `sys.device.drmnN.pp_power_profile_mode` (integer index) | upstream, set through the manager | integers listed by reading the file (profile ids 0x1-0x7, `include/kgd_pp_interface.h:166-172`); valid only after `manual` | `pp_power_profile_mode_values` from the manager | driver default | by policy |
| `power.policy` (manager config) | manager | {performance, balanced, power-saver} | `power.policy_values` | performance | balanced on battery, performance on AC |
| `power.hybrid.dgpu_sleep_after` (manager config, seconds) | manager | integer 5..3600 | `power.hybrid.dgpu_sleep_after_values` | 30 | 30 |
| `power.persistence` (manager config, per GPU) | manager | {on, off, auto} | `power.persistence_values` | auto | auto (section 6) |
| `hw.acpi.lid_switch_state` (string) | FreeBSD (`sys/dev/acpica/acpi.c:771`) | one of the sleep types in `kern.power.supported_stype` | `kern.power.supported_stype` | unset | the s2idle name on the laptop |
| gpukit `run.json`: `power_profile` | kit | {first-light, default, battery, ac} | schema enum | first-light | default |
| gpukit `run.json`: `idle_seconds` (idle window of pw-01..pw-14, pw-20d) | kit | integer 10..3600 seconds | schema range | 60 | 60 |

All values above are rejected, not clamped, when outside the table (a malformed `run.json` or a bad manager set returns an error naming the accepted values, for example `power.policy: "saver" not accepted; use one of: performance, balanced, power-saver`).

## 5. Power policy lives in the manager

The driver package provides mechanisms and the knobs in section 4. Policy (when to use which setting) lives in the
GPU manager, in gpusmid(8), because it must also act on NVIDIA and Intel devices and must be one place for the
fleet. gpusmid is the privilege broker for every set (GPU manager design, privilege model): its socket is group
restricted, it applies an allow-list with bounds, and logs each change with the requesting user.

Policy cases, all through gpusmid:
- **AC and battery profile switching.** gpusmid reads the AC state itself (`hw.acpi.acline`, `sys/dev/acpica/acpi_acad.c:172`,
  or the power profile event, `sys/sys/power.h:129-130`), so it does not depend on amdgpu's own AC handler (finding
  6). On change it writes the AMD performance level and profile (P07) through the validated set path, applies the
  ABM level (P12), and tells the NVIDIA back end the matching state.
- **Idle-down.** Where the platform gives no runtime PM (finding 1), gpusmid performs the idle-down the driver
  cannot: pick the lowest DPM level when a GPU has had no clients and no busy percent for `dgpu_sleep_after`
  seconds, and restore `auto` on first use. For the RX 7600 this is the only runtime saving; pw-14 measures whether
  it helps beyond what the card does itself.
- **Hybrid offload placement.** gpusmid decides which GPU renders a client and when the NVIDIA card may sleep: the
  default is the iGPU; the dGPU is used on request (a client marked high-performance, a compute job) and is allowed
  to sleep after the idle window.
- Every one of these set operations passes the strict accepted-values validation (section 4); a value outside the
  table is refused with the table in the error.

## 6. Conflict: NVIDIA persistence versus power-down

gpusmid's NVIDIA persistence holds `/dev/nvidiaN` open (the GPU manager design, gpusmid duty 1). A GPU held open by a
persistent client cannot be powered down to its lowest state or into D3cold, which breaks P20 (expected: UNVERIFIED
until pw-20b measures the idle watts with and without the open handle). Persistence must therefore be policy-driven,
not a fixed daemon behaviour:
- Laptop on battery: persistence **off** for the dGPU, so it can idle low and, where `_PR3` exists, go to D3cold.
- Laptop on AC: `auto` (off while idle, on when a compute client has run recently).
- Compute hosts and servers: **on**, to avoid the initialisation cost on every job.
The setting is the `power.persistence` knob (section 4), per GPU. The kit records the NVIDIA idle P-state and watts
with persistence on and off (pw-20b).

## 7. Measurement

Reference figure source: the vendor's published battery capacity of the laptop gives the available watt-hours; the
reference drain per hour for each state is taken from the best result on the same hardware under a reference
FreeBSD configuration with no GPU power features, plus the same state measured on a Linux install of the same
laptop where one is available (UNVERIFIED: no Linux run exists yet). No figure is quoted until a run exists.

States, each measured over a fixed idle window (`idle_seconds`), with a stated brightness and the same background load:

| State | Procedure | Recorded |
|---|---|---|
| Panel-on idle | desktop idle, brightness at a fixed backlight level, no clients | percent drain per hour, watts |
| Panel-off | panel blanked (P09), system awake | percent drain per hour, watts |
| Video | a fixed clip decoded by VAAPI (P04), fixed brightness | percent drain per hour, watts |
| Suspended | s2idle (P15) for a fixed window | percent drain per hour |

Source: the battery rate and remaining capacity from `hw.acpi.battery.*` (`sys/dev/acpica/acpi_battery.c:502-512`
publishes `life`, `time` and `rate`; the unit of `rate` depends on the battery's reporting and is read from `hw.acpi.battery.info`, UNVERIFIED). Drain per hour is computed from the capacity delta over the window, not
from the instantaneous rate, which is noisy.

How the self-recording test boot records it: each state is a kit step (pw-NN) that writes one JSONL object: schema
version (number plus integer parts), host identity, step id, the state, start and end capacity (mWh), window length
(seconds), derived drain per hour, AC state, brightness, the tunable read-backs (section 4), pass or fail, and the
evidence path. The kit refuses to run a battery step on AC, and a desktop (no battery) records only watts from the
GPU's own power sensor (`AMDGPU_INFO_SENSOR` average power, `amdgpu/amdgpu_kms.c:1057`). The kit then returns to the
normal boot environment, as the plan requires.

## 8. Manager integration (gpu-smi work needed)

Per row, the function group, the back end and the source tag in the GPU manager design. The tags are `native-ioctl`
(the DRM `AMDGPU_INFO` ioctl) and `native-sysctl` (the `sys.device.drmnN.*` bridge). "Gap" marks what the design
already lists as not bridged.

| ID | gpu-smi function group | Back end | Source tag | Gap |
|---|---|---|---|---|
| P01 | `query -d power` (GFXOFF state, count) and `set perf.*` | amdgpu | none today | GFXOFF counters are debugfs only; lindebugfs is mounted but empty. Needs a bridge |
| P02-P06 | `query -d clock,video,util` (busy, gating state) | amdgpu | `native-sysctl` (`gpu_busy_percent`, `vcn_busy_percent`) | video busy and gating state reach userland only through `gpu_metrics`, which is bridged as a 2-byte placeholder |
| P07 | `query -d clock,power`; `set perf.level`, `set profile`, `set clock.level` | amdgpu | `native-sysctl` (`power_dpm_force_performance_level`, `pp_power_profile_mode`, `pp_dpm_*`) | write path through the bridge is unverified (first Phase 2 item of the design) |
| P08 | none | none | none | no platform profile source; policy replaces it |
| P09 | `display` | generic (KMS) | `native-ioctl` (KMS) | none |
| P10-P12 | `display` (PSR, IPS state not exposed by KMS); `set` ABM property | amdgpu, generic | KMS property | no IPS or PSR status ioctl or sysctl (UNVERIFIED) |
| P13 | `query -d pcie` | amdgpu, nvidia-rm | `native-sysctl` (`pp_dpm_pcie`) | `pciconf -lbc` needs root; design degrades and says so |
| P14 | `set perf.level` (idle-down policy) | amdgpu | `native-sysctl` | none beyond P07 |
| P15-P16 | none (kernel sleep path); `bugreport` records state | all | none | suspend flags are kit-logged, not a manager function |
| P17 | none | none | none | host policy through `hw.acpi.lid_switch_state` |
| P18-P19 | `display` | generic | `native-ioctl` (KMS) | none |
| P20 | `query -d power`, `set persistence` | nvidia-rm (and tier 2/3 for watts) | RM ioctl or `vendor-lib` for power | NVIDIA power draw is not in the RM SDK; needs the NVML tier or the kernel tier |
| P21 | `query -d temp,power,fan` | amdgpu | `native-ioctl` (`AMDGPU_INFO_SENSOR`: edge temp, average power) | hwmon power cap, junction and memory temperature, and fan are not bridged (source reported as `unsupported:no-hwmon-bridge`); `gpu_metrics` is a placeholder |

The work for the manager, written to become tickets:
1. A policy engine in gpusmid: AC and battery inputs, `power.policy`, idle-down, per-GPU policy table, with an audit log entry per change.
2. A `power` verb in gpu-smi (`gpu-smi power show|set`) for policy, with a `--json` view and a `<knob>_values` listing for each accepted set.
3. GFXOFF counters and status: a debugfs-to-sysctl bridge (kernel side) and an amdgpu back-end reader.
4. The `gpu_metrics` binary-attribute bridge (kernel side) and its decode, for video busy, throttle state and temperatures.
5. The hwmon bridge for power cap, fan and junction and memory temperature (kernel side), then `set fan` and `set power.cap`.
6. NVIDIA persistence as a policy-driven setting (section 6), including releasing the device handle when the policy says off.
7. Hybrid placement: gpusmid exposes which GPU a client should use and when the dGPU may sleep; a hook for the compositor.
8. NVIDIA idle P-state and power draw in `query -d power` for the arm64 test host and laptop (P20a-P20d), from the NVIDIA back end.
9. A read of the battery state (`hw.acpi.battery.*`) in the sampler so the battery steps can be recorded by one component.
10. Verify the write path through `sys.device.drmnN.*` on a test boot before any set is shipped.
