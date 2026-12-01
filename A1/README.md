# A1 - Base bump to drm_v6.12.110_2 and amd64 build-only of the Strix IP blocks

Work package A1 of the Radeon 890M (Strix Point) plan, Track #2609. Scope and
done-when come from PLAN.md section 8, entry A1.

Everything here was produced by reading and building. Nothing was loaded, no
module was attached, no kernel was rebooted, no package was installed.

## What was done

1. Read the upstream delta from drm_v6.12.110_1 to drm_v6.12.110_2 (7 commits,
   19 files) and recorded what each change means for the Strix work.
2. Bumped the overlay pin from drm_v6.12.110_1 to drm_v6.12.110_2 in
   cloudbsd-ports-overlay (graphics/drm-612-kmod), with the new distinfo.
3. Confirmed the four overlay patches still apply to the _2 tree.
4. Built drm-kmod _2 for amd64 on a fleet amd64 builder, with the Strix IP
   objects in the build, and did not load it.
5. Built drm-kmod _2 for arm64 on the RX 7600 host, with the same overlay
   patches plus the arm64 DC_FP patch.
6. Checked both builds for unresolved symbols and recorded the symbol diff
   against the arm64 RX 7600 build.

## Files

| File | What it is |
|---|---|
| `FINDINGS.md` | The delta analysis, the pin bump, the build evidence and the symbol diff, with the raw command output |
| `overlay/drm-612-kmod-pin-bump.diff` | The overlay change: the pin bump, the PORTREVISION and the new distinfo |
| `overlay/README.md` | What the overlay change is and how to apply it |
| `tools/kmod-symbols.sh` | The symbol checker and differ |
| `tools/strix-objects.sh` | The check that a build's object tree holds the Strix IP block objects |
| `tools/summarize-build-log.sh` | Reduces a build log to its exit status, its modules and its diagnostics |
| `tools/README.md` | What the tools do, how to run them, what they do not do |
| `logs/amd64-build-summary.txt` | Summary of the amd64 tree build |
| `logs/amd64-port-build-summary.txt` | Summary of the amd64 build through the ports framework |
| `logs/arm64-build-summary.txt` | Summary of the arm64 tree build |

## Done-when status

| Done-when item (PLAN.md section 8, A1) | Status | Where the evidence is |
|---|---|---|
| Both builds link with zero unresolved symbols outside the kernel/linuxkpi export set | met | FINDINGS.md, "Unresolved symbols" |
| The symbol diff is recorded | met | FINDINGS.md, "Symbol diff" |
| The overlay patches still apply to _2 | met | FINDINGS.md, "Overlay patches against _2" |
| The arm64 build's object list contains amdgpu_acpi.o and the dcn35/dcn351 objects (checked by a grep that fails if they are absent) | met | FINDINGS.md, "Strix IP objects in the build" |
| The RX 7600 attaches and modesets on amp001 with the _2 arm64 build | NOT met | see "What is left" in FINDINGS.md |

The last item is not met, and the reason is stated in FINDINGS.md: it needs a
kernel module load on the shared host, which this round was not allowed to do.
