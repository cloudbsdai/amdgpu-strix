# A6. Strix delta list

Work package A6 of #2297, child work package #2614. The reading task: diff the
MIT amdgpu/DC/PM sources between `drm_v6.12.110_2`, `drm_v6.14` and current
upstream amdgpu for the subsystems the Radeon 890M (Strix Point) runs, list
the backport candidates with a path and a one-line reason each, and record the
base decision.

## Result in one line

**Stay on `drm_v6.12.110_2` (the 6.12-lts branch), and hand-pick the nine backports in
`DELTA-LIST.md` into overlay patches.** `drm_v6.14` and port `master` are frozen trees that
lack two fixes the 6.12-lts branch has, so moving base would import two regressions.

## Files

| File | What it is |
|---|---|
| `DELTA-LIST.md` | the delta list: scope, method, ten candidates (nine backports, one already present) with paths and reasons, the APU suspend finding, the base decision and its consequences for A1/A2/A3/A5 |
| `tools/README.md` | how the two helper scripts work and how to reproduce the delta |
| `tools/strix-delta-scan.sh` | ranks scoped files that differ between two trees |
| `tools/fetch-scope-commits.sh` | lists upstream commit subjects touching the scope in a date window |
| `logs/licence-audit.txt` | licence header of every source file opened for this package; all MIT |
| `logs/scoped-delta-6.12.110-to-6.14.txt` | ranked scoped delta, 6.12.110 -> 6.14 |
| `logs/scoped-delta-6.14-to-master.txt` | ranked scoped delta, 6.14 -> master |
| `logs/port-delta-vs-upstream-6.12.110.txt` | port tree against upstream 6.12.110, scoped |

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

Only MIT-headed files were opened: the 49 entries in `logs/licence-audit.txt`
are all MIT. No GPL file, no Linux core file and no nouveau file was read.
