# Strix backport list: 6.12.110 -> 6.14 -> current upstream

## Result in one line

**Stay on `drm_v6.12.110_2` (the 6.12-lts branch), and hand-pick the nine backports in
this document into overlay patches.** `drm_v6.14` and port `master` are frozen trees that
lack two fixes the 6.12-lts branch has, so moving base would import two regressions.

## Headline findings

1. **The port's `master` is not an upstream branch.** It is `drm_v6.14` plus 25
   FreeBSD port commits. The three trees the task names are therefore not
   three points on one line.
2. **`drm_v6.12.110_2` tracks upstream 6.12.110, not upstream v6.12.** Upstream
   6.12.110 is dated 2026-09-14, about nine months of stable fixes newer than
   the v6.12 tag. Diffing against v6.12 would overstate the work.
3. **`drm_v6.14` and port `master` are frozen; 6.12-lts is alive.** v6.14 was
   cut 2025-03-24 and never took another fix, while 6.12.y kept taking
   backports. The two branches share no ancestry in either direction
   (923 commits one way, 751 the other).
4. **6.14 and master lack two fixes that 6.12-lts has**: the APU S3/s0ix flag
   revert (upstream `ce8f7d95899c`) and the Panel Replay vtotal guard
   (upstream `bd00b29b5f23`). Moving base would import both regressions,
   in the two areas the 890M is most likely to fail.
5. **Only 69 scoped files differ** from 6.12.110 to 6.14, against 677 for the
   whole `drivers/gpu/drm/amd` tree.
6. **GC 11.5 cleaner shader is the one must-have.** Upstream `2ec0a7c337fd`;
   the 6.12.110 baseline has none of it (no `.asm`, no header, no
   `cleaner_shader_gpu_addr` reference).
7. **The plan's `dcdebugmask` first-light value is confirmed.** `0xc10` is
   `DC_DISABLE_IPS|DC_DISABLE_REPLAY|DC_DISABLE_PSR`; the bit values and enum
   line numbers in section 8a match the tree.
8. **The plan's two DC_FP "confirmed sites" check out.** `dcn35_resource.c:1972`
   and `dcn351_resource.c:1950` are unguarded `dml_init_instance()` calls that
   dispatch into `dml/dcn31/display_mode_vba_31.c`, which has 647 float uses and
   no `DC_FP` guard of its own.

## Scope and licensing

Only MIT-headed files were opened: the 49 entries in [licence-audit.md](licence-audit.md)
are all MIT. No GPL file, no Linux core file and no nouveau file was read.

## Method and candidates

Reading task: diff the MIT amdgpu/DC/PM sources that
Strix Point (Radeon 890M, Ryzen AI 9 HX 370) actually executes, list the backport candidates with
a file path and a one-line reason each, and record the base decision.

## 0. What was compared

Four trees, all read under the MIT/BSD-only rule (no GPL file was opened; the licence of every
file opened is listed in [licence-audit.md](licence-audit.md)).

| Label | Tree | What it is |
|---|---|---|
| `up-6.12.110` | upstream Linux v6.12.110 (gregkh/linux, tag 2026-09-14) | the true upstream base of the port |
| `up-v6.14` | upstream Linux v6.14 (2025-03-24) | the alternative base |
| `up-master` | upstream Linux master, 19cc08c1a6a6, 2026-11-30 (7.4-rc5) | current upstream amdgpu |
| `fbsd-6.12.110_2` | freebsd/drm-kmod `drm_v6.12.110_2` | the port tree actually shipped |

`freebsd/drm-kmod` master is **not** an upstream branch: it is `drm_v6.14` plus 25 FreeBSD
port commits (`git log --oneline drm_v6.14..master` in the port repository). `drm_v6.12.110_2`
is the port of upstream **6.12.110**, not of upstream v6.12: the port's `6.12-lts` branch tracks
the stable series. Upstream v6.12.110 is dated 2026-09-14, so the 6.12-lts branch already
contains roughly nine months of fixes that upstream v6.12 (2024-11-17) does not.

**This is the single most important fact in this document.** A delta measured against upstream
v6.12 overstates the work by about nine months of stable fixes.

### Scope actually diffed

Only the files Strix Point runs, plus the shared paths they pull in:

- GC 11.5: `amdgpu/gfx_v11_0.c`, `gfx_v11_0.h`, `gfx_v11_0_3.c/h`, `soc15.c/h`, `soc15d.h`,
  `soc15_common.h`, `amdgpu_discovery.c`
- DCN 3.5 / 3.5.1: `display/dc/*/dcn35/*`, `display/dc/*/dcn351/*` (20 sub-directories:
  clk_mgr, dccg, dio, dml, dpp, dsc, dwb, hubbub, hubp, hwss, irq, mmhubbub, opp, optc, pg,
  resource) plus the shared DML2 layer `display/dc/dml2/*` that DCN 3.5 calls into
- SMU 14.0: `pm/swsmu/smu14/*`, `pm/swsmu/amdgpu_smu.c`
- VCN 4.0.5: `amdgpu/vcn_v4_0_5.c/h`
- VPE 6.1: `amdgpu/vpe_v6_1.c/h`, `amdgpu/amdgpu_vpe.c/h`
- IPS / PSR / Panel Replay: `include/amd_shared.h` DC_FEATURE_MASK, `display/dc/core/dc.c`,
  `display/dc/hwss/dcn35/dcn35_hwseq.c`, `display/dc/dml2/*`
- APU suspend: `amdgpu/amdgpu_acpi.c`, `pm/amdgpu_pm.c`

Result: **69 scoped files differ** between 6.12.110 and 6.14, and **126** between 6.14 and
master. For scale, the whole `drivers/gpu/drm/amd` tree differs in 677 files from 6.12.110 to
6.14 and 1479 files from 6.14 to master. The scoped set is 10% of that.

A note on the DML2 scope, because it is easy to get wrong: `display/dc/dml2/dml21/` is **not**
the DCN 3.5 path. In `dml2_wrapper.c`, `dml21_create()` is reached only when
`in_dc->debug.using_dml21` is set and the DC version is `DCN_VERSION_4_01` or
`DCN_VERSION_3_2`; DCN 3.5 and 3.5.1 select `dml_project_dcn35` / `dml_project_dcn351` on the
DML2.0 (`dml2_architecture_20`) path instead. The shared DML2.0 files at the top of
`display/dc/dml2/` are the ones Strix Point runs. The `dml21/src/` tree is the DML2.1
implementation for DCN 4.0x.

The port tree against upstream 6.12.110 differs in only 6 scoped files, and every difference is
the port's own build and ACPI-API adaptation, not upstream logic: `amdgpu_acpi.c` (114 lines,
ACPI `count`/`pointer` renamed to `Count`/`Pointer` for FreeBSD's ACPI), `pm/amdgpu_pm.c`
(20 lines), `dml2/dml21/dml21_wrapper.c` (2 lines) and three Makefiles that only exist in the
port. So for these paths the FreeBSD tree *is* upstream 6.12.110.

### Method

`tools/strix-delta-scan.sh` walks the scope list over two trees, counts changed lines per file,
and emits the ranked table. `tools/fetch-scope-commits.sh` asks the upstream GitHub API for the
commit subjects touching each scoped path in a date window, which is what turns a line count into
a named, attributable candidate. Logs are kept in `build-evidence/`.

Two upstream commit windows were harvested:

- 6.12.110 -> 6.14: 200 commits touching the scope
- 6.14 -> master: 759 commits touching the scope

One note on how the scope was set, because it changed the result: the first pass scoped the
DML2 layer as `display/dc/dml2/dml21/*` only. That is the DCN 4.0x / 3.2 DML2.1 implementation
and Strix Point does not run it. The scope now includes the shared DML2.0 files at
`display/dc/dml2/`, which DCN 3.5 does run, and that took the count from 36 to 69 files.

## 1. Candidate backports

Ordered by risk of a dark panel on first light. Every line was checked against the code in
`up-6.12.110` and against the port tree `drm_v6.12.110_2`; "absent from 6.12.110" means the fix
is not in our baseline and has to be brought in by hand.

### 1.1 Must backport (GC 11.5 correctness)

| # | File | Reason |
|---|---|---|
| BP1 | `drivers/gpu/drm/amd/amdgpu/gfx_v11_0.c` + `gfx_v11_0_3_cleaner_shader.asm` + `gfx_v11_0_cleaner_shader.h` | GC 11.5.0/11.5.1 cleaner shader is absent from 6.12.110; without it the LDS/VGPR/SGPR clear between processes never runs on the 890M. Upstream commit `2ec0a7c337fd` (2025-03-20, "drm/amdgpu/gfx11: Add Cleaner Shader Support for GFX11.5 GPUs"), which is the one upstream change in this set that is *specifically* about GFX 11.5. |

`2ec0a7c337fd` itself is a 14-line addition to `gfx_v11_0.c`, but it drags in two new files: the
`.asm` cleaner shader and its generated header. The patch is small; the two new files are the
actual payload, and both are MIT. The 6.12.110 baseline has the surrounding machinery
(`amdgpu_gfx_cleaner_shader_sw_init` exists in `amdgpu_gfx.c`), so only the GFX11.5 case and the
two files are missing.

Verified: `gfx_v11_0_3_cleaner_shader.asm` and `gfx_v11_0_cleaner_shader.h` are **absent** from
`up-6.12.110` and from the port tree, and **present** in `up-v6.14` and in the port's
`drm_v6.14`/`master`. `cleaner_shader_gpu_addr` appears 0 times in 6.12.110's `gfx_v11_0.c` and
once in 6.14's.

### 1.2 Should backport (APU-specific, security and correctness)

| # | File | Reason |
|---|---|---|
| BP2 | `drivers/gpu/drm/amd/amdgpu/amdgpu_acpi.c` | ATIF buffer length validation is missing from 6.12.110: the driver trusts a firmware-supplied length field before reading the buffer. Upstream `b978b7d43963` (2026-05-18, "drm/amdgpu: Validate ATIF buffer length before use"). The 890M is an APU and reaches the ATIF path, so this is the one security-relevant gap in the scope. |
| BP3 | `drivers/gpu/drm/amd/amdgpu/amdgpu_acpi.c` + `amdgpu_acpi.h` | SRAT lookup for GPU-local memory is missing; upstream `65f78c64212b` (2026-08-31). Sets the UMA framebuffer size on an APU, which is what the 890M's display memory is carved from. |
| BP4 | `drivers/gpu/drm/amd/amdgpu/amdgpu_acpi.c` | UMA allocation-size helpers missing; upstream `379a3160633a` and `6f3b631e395b` (2025-12-12), which parse the ATCS mask's UMA size get/set bits. Without them the APU UMA size is whatever the firmware default is, not what the platform asks for. |
| BP5 | `drivers/gpu/drm/amd/amdgpu/amdgpu_acpi.c` | ACPI device leak on the XCC enumeration path; upstream `9211ef48b31e` (2026-09-16) and `c9be63d56578` (2026-01-29). A leak on every attach is small but it is on the attach path we will exercise once per boot. |

### 1.3 Already in the baseline, do not lose

| # | File | Reason |
|---|---|---|
| BP6 | `drivers/gpu/drm/amd/display/dc/core/dc.c` + `display/dc/hwss/dcn35/dcn35_hwseq.c` | Do not enable Panel Replay while a vtotal update is pending; upstream `bd00b29b5f23` (2025-02-13). Replay is enabled by default on DCN 3.5; the first-light profile (`0xc10`) disables it, so the guard matters only once Replay is switched back on after first light. It is **already in our baseline**: `timing_adjust_pending` occurs 6 times in `drm_v6.12.110_2`'s `display/dc/core/dc.c`. **No backport needed, and do not lose it**: `drm_v6.14` and port `master` do not have it, so moving base would drop it. |

### 1.4 Backport only if a panel problem shows up

| # | File | Reason |
|---|---|---|
| BP7 | `drivers/gpu/drm/amd/display/dc/hwss/dcn35/dcn35_hwseq.c` + `dcn35_init.c` | Power up all gating blocks when releasing the DCN35 hardware; upstream `149bacfe9c59` (2024-12-05). A DCN 3.5 power-sequencing fix that may matter for a stable first light. Not present in the 6.12.110 baseline. |
| BP8 | `drivers/gpu/drm/amd/display/dc/clk_mgr/dcn35/dcn35_clk_mgr.c` | Correct register address in DCN35; upstream `f88192d2335b` (2025-01-15). One-line change. Not present in the 6.12.110 baseline. |
| BP9 | `drivers/gpu/drm/amd/display/dc/clk_mgr/dcn35/dcn35_clk_mgr.c` | Exclude clkoffset and IPS setting for DCN 3.5.1 specifically; upstream `b9e124a565c9` (2025-01-10). This is the IPS interaction that the first-light profile wants to suppress, and DCN 3.5.1 is a Strix Point variant. |
| BP10 | `drivers/gpu/drm/amd/display/dc/resource/dcn351/dcn351_resource.c` | Correct the DCN 3.5.1 DPM clock table from the PM firmware interface; upstream `cb49aefb1969` (2024-11-18). Clock table correctness for the 3.5.1 part. |

### 1.5 Deliberately not backported

| Change | Why not |
|---|---|
| The rest of the `amdgpu_ip_block` API conversion (`void *handle` -> `struct amdgpu_ip_block *ip_block`) | Most of this conversion is already done in 6.12.110 (82 of the 85 `amdgpu/` files that use the new signature in 6.14 already use it in 6.12.110), so the delta is the remaining stragglers: `amdgpu_acp.c`, `amdgpu_isp.c`, `amdgpu_psp.c`, `amdgpu_vpe.c`, `amdgpu_vkms.c` and the older `gfx_v6_0`..`gfx_v12_0` and `dce_v*` blocks. It is a pure API reshuffle with no behaviour change for the 890M. Pulling the rest of it into a tree that will also carry hand-picked fixes multiplies the conflict surface for zero functional gain on first light. |
| VCN 4.0.5 instance splitting (`f98675638f0a`, `bee48570cf8e`, `c07c0c0df920`, `ecc9ab4e924b`, `c51aa7923e28` and relatives, 2024-11) | Large refactor of the VCN block into per-instance code. The 890M has one VCN instance, so the refactor buys nothing now and would put the VCN 4.0.5 file (757 changed lines from 6.14 to master) at the centre of the merge. |
| `smu_v14_0_2_ppt.c` rework (962 changed lines 6.14 -> master) | SMU 14.0.2 is Strix Halo, not Strix Point. Out of scope for the 890M. |
| SMU 13.0.12 support (`1d5b62e3f82a`, `a03f5f8d56a7`) | SMU 13.0.x is Navi 4x-class silicon, not the 890M's SMU 14.0.0. |
| GFX 12.x and GFX 9.5.0 additions, Navi 4x discovery paths | Other silicon. |
| `amdgpu_discovery.c` refresh-NPS-info rework (1700 changed lines 6.14 -> master) | Mostly new-ASIC plumbing; the 890M's discovery path is the generic IP-discovery class match and does not depend on it. |

## 2. The decisive finding: `drm_v6.14` and port `master` are frozen, 6.12-lts is alive

This is the result that decides the base, and it inverts one of the plan's assumptions.

Upstream commit `3a9626c816db` (2024-02-08, "drm/amd: Stop evicting resources on APUs in
suspend") added `amdgpu_choose_low_power_state()` and the `in_s0ix` / `in_s3` flag selection into
`amdgpu_device_prepare()`. Upstream reverted it on 2025-05-07 with `ce8f7d95899c`: the flags are
set in `prepare()`, which is shared by S3/s0ix and S4, so entering S4 sets the s3/s0ix flags too
and breaks the driver's assumption that they are mutually exclusive.

The same holds for the Panel Replay guard `bd00b29b5f23` (2025-02-13, "Do not enable replay when
vtotal update is pending"), which added the `timing_adjust_pending` flag.

Neither fix is in the upstream v6.13 or v6.14 release tags. Both are in upstream 6.12.y (as
`v6.12.110`) and in upstream master. The reason is the release timeline:

| Upstream tree | Date | APU suspend fix | Panel Replay guard |
|---|---|---|---|
| v6.12 | 2024-11-17 | no | no |
| v6.13 | 2025-01-19 | no | no |
| v6.14 | 2025-03-24 | no | no |
| v6.15 | 2025-05-25 | **yes** | **yes** |
| v6.12.110 (6.12.y stable) | 2026-09-14 | **yes** | **yes** |
| master | 2026-11-30 | **yes** | **yes** |

v6.13 and v6.14 are **frozen release tags**: they were cut in January and March 2025 and never
took another fix. The 6.12.y stable tree kept taking backports and, by September 2026, has both
fixes. The FreeBSD port mirrors this exactly:

| Port ref | APU suspend fix | Panel Replay guard |
|---|---|---|
| `drm_v6.12.110_1` | **yes** | **yes** |
| `drm_v6.12.110_2` | **yes** | **yes** |
| `6.12-lts` branch | **yes** | **yes** |
| `drm_v6.13` | no | no |
| `drm_v6.14` | no | no |
| `master` (= `drm_v6.14` + 25 port commits) | no | no |

Verified in the trees: `choose_low_power_state` occurs 0 times in `drm_v6.12.110_2`'s
`amdgpu_acpi.c` and `amdgpu_device.c`, and 2 and 1 times respectively in `drm_v6.14`'s and
`master`'s. `amdgpu_device_prepare()` in port `master` still calls
`amdgpu_choose_low_power_state()` and still has the `in_s0ix = in_s3 = in_s4 = false` cleanup on
the error path. `timing_adjust_pending` occurs 6 times in `drm_v6.12.110_2`'s
`display/dc/core/dc.c` and 0 times in `drm_v6.14`'s or `master`'s.

The port's branch structure confirms the liveness asymmetry. Between `drm_v6.14` and the
`6.12-lts` branch there are 923 commits, of which 901 carry an upstream `drm/` or `amdgpu/`
subject; 719 of them touch `drivers/gpu/drm/amd`. Going the other way, 751 upstream commits in
`drm_v6.14` are absent from `6.12-lts`. Neither branch is a subset of the other: `6.12-lts` is
a live stable branch that keeps taking upstream backports, and `drm_v6.14` is a frozen snapshot.

Consequence for the base decision: **moving to `drm_v6.14` or to port `master` would import two
regressions that the 6.12-lts branch does not have**: the APU S3/s0ix flag bug, which is exactly
where C3 (s2idle suspend and resume) would break, and the Panel Replay vtotal guard, which is
exactly where a misbehaving eDP panel would be investigated once Replay is switched back on (the
first-light profile turns Replay off). The plan's stated assumption that 6.14 is "master, no lts branch" while 6.12-lts is a
backport treadmill has it backwards.

## 3. Base decision

**Stay on `drm_v6.12.110_2` (the 6.12-lts branch), and hand-pick the nine backports in
section 1 (BP1-BP5, BP7-BP10; BP6 is already in the baseline) into overlay patches.** Do not move to `drm_v6.14` and do not move to port master.

Reasons, in order of weight:

1. `drm_v6.14` and port `master` are **frozen** trees and lack two fixes that 6.12-lts has
   (section 2): the APU S3/s0ix flag revert and the Panel Replay vtotal guard. Moving to 6.14
   would import both regressions, in the two areas the 890M is most likely to fail (suspend, and
   the internal panel).
2. The 6.12-lts branch is upstream 6.12.110 (2026-09-14), so it holds about nine months of
   stable fixes that a diff against upstream v6.12 would have hidden, and about eighteen months
   more than the v6.14 tag (2025-03-24).
3. The remaining hand-picked work is small: one GC 11.5 change with two new MIT files, four
   ACPI/ATIF changes, and five DCN 3.5 display changes. The alternative is re-basing 677
   changed files in `drivers/gpu/drm/amd`, of which 239 are in `amdgpu/` alone. Most of that
   churn is the tail of the `amdgpu_ip_block` API conversion and the VCN instance split,
   neither of which changes behaviour for a single-GPU APU.
4. The port's arm64 patches and the RX 7600 baseline stay valid on 6.12-lts. The base update already depends
   on the overlay applying to `_2`.

### Consequences for the other planned work

- **Base bump to `_2`**: the bump is 6.12.110_1 -> 6.12.110_2. In the port repository that
  is 7 commits and 19 files (216 insertions, 10 deletions), none of them in the Strix scope: the
  scoped delta from `_1` to `_2` is **zero files**. The commits are the port's own: VRAM
  reservation around the EFI framebuffer, refusing to attach a GPU that was used and would not be
  reset, keeping MMIO mapped until `amdgpu_device_fini_sw()`, the managed-memory type fix, the
  GGTT teardown fix, the `LINUXKPI_GENSRC` build change and two i915 fixes. So the base update's symbol diff
  should be recomputed against `_2` as the plan says, but the expectation is that the Strix
  scope is byte-identical between `_1` and `_2`, and the base update must not drop either of the two fixes in
  section 2.
- **DC_FP audit** (for dcn35/dcn351/dml2/dml21): the paths are as the plan states, but note
  they are spread over 20 per-function sub-directories under `display/dc/`, not over a single
  `display/dc/dcn35/` directory. The DC_FP audit scope list in the plan (`resource/dcn35`,
  `resource/dcn351`, `dml/dcn35`, `dml/dcn351`, `dml2`, `dml2/dml21`, `clk_mgr/dcn35`) is
  correct but incomplete: `dio/dcn35`, `dccg/dcn35`, `dwb/dcn35`, `dsc/dcn35`, `hubbub/dcn35`,
  `hubp/dcn35`, `hwss/dcn35`, `hwss/dcn351`, `irq/dcn35`, `irq/dcn351`, `mmhubbub/dcn35`,
  `opp/dcn35`, `optc/dcn35`, `pg/dcn35`, `dpp/dcn35` also exist and are in scope for the audit.
  Two corrections to that scope: the shared DML2.0 files at the top of `display/dc/dml2/`
  (`dml2_translation_helper.c`, `dml2_wrapper.c`, `dml2_dc_resource_mgmt.c`,
  `display_mode_core.c`) are on the DCN 3.5 path and must be scanned, while
  `display/dc/dml2/dml21/` is the DCN 4.0x / 3.2 DML2.1 implementation and is not executed by
  the 890M, so it is lower priority for a Strix-only audit. On the float scan itself, note that
  the two "confirmed sites" the plan names (`dcn35_resource.c:1972`,
  `dcn351_resource.c:1950`) are calls to `dml_init_instance()`, which selects
  `DML_PROJECT_DCN31` and therefore the DML1 `dml31_funcs` table. Those entry points resolve
  to `dml/dcn31/display_mode_vba_31.c`, which has 647 float/double uses and **no** `DC_FP`
  guard of its own, so the call sites in `dcn35_resource.c` and `dcn351_resource.c` are
  unguarded entry into float code exactly as the plan says. The plan's two sites check out; the
  scan must follow the call into `dml/dcn31/` rather than looking for `float` in
  `resource/dcn35` and `resource/dcn351`, which contain none directly. Direct float users in
  the DCN 3.5 files are `dml/dcn35/dcn35_fpu.c` (4), `dml/dcn351/dcn351_fpu.c` (3),
  `hwss/dcn35/dcn35_hwseq.c` (1) and `dio/dcn35/dcn35_dio_stream_encoder.c` (1).
- **Firmware fetch**: upstream 6.12.110 has **more** `ip_discovery` references than 6.14
  (39 against 22), so the firmware manifest is not smaller on 6.12-lts. The plan's firmware-fetch done-when
  ("the dry run fails unless the PCI-ID-derived set equals the set extracted from the driver
  objects") is unaffected, but the manifest generator must read the 6.12-lts object list.
- **Test kit (gpukit)**: the first-light profile `amdgpu_dcdebugmask=0xc10` is still correct on
  6.12-lts. Verified bit values in the tree's `include/amd_shared.h`: `DC_DISABLE_PSR = 0x10`
  (line 281), `DC_DISABLE_PSR_SU = 0x200` (308), `DC_DISABLE_REPLAY = 0x400` (313),
  `DC_DISABLE_IPS = 0x800` (322), `DC_DISABLE_IPS_DYNAMIC = 0x1000` (328). `0xc10` is
  `0x800|0x400|0x10`, that is IPS, Panel Replay and PSR all disabled by the profile. It does not
  set `DC_DISABLE_IPS_DYNAMIC` (0x1000), which is redundant when IPS is already off. The plan's first-light value
  and the enum line numbers in section 8a are confirmed against the tree.

### Review-open items from the parent commit that this package touches

The parent commit `8650d7a` left a "Review-open" list. One of its items touches this list's scope and is
resolved here:

- *"dcdebugmask bits vs the first-light value"*: resolved above. The bits are confirmed against
  the tree and `0xc10` is the correct IPS + Replay + PSR-off value on 6.12-lts. No change to the
  plan's table is needed.

The other review-open items belong to the firmware fetch tool (firmware hash, load gate on the PCI ID, fetch triggers),
the DC_FP audit (scope vs done-when) and the first-light and s2idle work (failure message, operator feedback,
`kern.power.suspend` value). None of them is a source-diff question, so they are left to their
owners.

## 4. What is not settled by this package

- The 890M's exact IP versions are read from the device at attach. This package assumes GC 11.5.0,
  DCN 3.5.0/3.5.1, SMU 14.0.0, VCN 4.0.5, VPE 6.1 from the plan; BP1's cleaner-shader case
  covers GC 11.5.0 and 11.5.1, but if the device reports a different GC version the candidate
  list must be revisited.
- The DCN 3.5.1 versus 3.5.0 split (BP9, BP10) cannot be resolved without the laptop.
- Whether the 890M needs the DCN35 gating-block fix (BP7) or the clock-table correction (BP8) is
  a runtime question, answered by first light on the laptop.
- Upstream master is 7.4-rc5 and moves fast; the 759-commit window between 6.14 and master was
  scanned for candidates but not every commit was individually adjudicated. The ten
  candidates in section 1 (nine backports plus the already-present BP6) were each checked against the source.
