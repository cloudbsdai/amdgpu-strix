# amdgpu-strix

Support for the AMD Radeon 890M (Strix Point, RDNA 3.5) in the FreeBSD amdgpu
driver (drm-kmod). The package collects the overlay patches, the checking
tools, the tests and the written findings for bringing the Strix Point iGPU up
on amd64 and arm64.

## Status

Work so far is reading and building only. The drm-kmod pin moves to
`drm_v6.12.110_2` and the Strix IP blocks build for amd64 and arm64 with no
unresolved symbols. The base decision is to stay on the 6.12 long-term branch
and hand-pick nine backports. No module has been loaded on Strix Point
hardware yet, so first light, suspend and the display power features are
untested. [docs/plan.md](docs/plan.md) lists what comes next.

## Layout

| Path | What is in it |
|---|---|
| `overlay/` | drm-kmod port patches (the pin bump to `drm_v6.12.110_2`) and how to apply them |
| `tools/` | helper scripts: symbol and object checks for a built module, build-log summaries, delta scans; see `tools/README.md` |
| `tests/` | positive and negative tests for every tool; `sh tests/run.sh` runs them all |
| `docs/` | the plan, the power-save design and test matrix, the base update, the backport list, the licence audit and the build evidence; see `docs/README.md` |

## Running the tests

    TMPDIR=<scratch dir> sh tests/run.sh

The tests need `cc` and `nm`; the delta tests use a fake `gh`.
