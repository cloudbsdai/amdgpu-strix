# A6 tools

Two read-only helpers used to produce `../DELTA-LIST.md`. Neither writes to a
source tree, neither loads a module, neither installs anything. Both are
BSD-2-Clause.

## `strix-delta-scan.sh`

Ranks the scoped amdgpu files that differ between two trees, by changed-line
count. The scope is the set of paths the Strix Point (Radeon 890M) actually
executes: GC 11.5, DCN 3.5/3.5.1, SMU 14.0, VCN 4.0.5, VPE 6.1, IPS/PSR/Panel
Replay and the APU suspend path.

```
./strix-delta-scan.sh <treeA> <treeB> [scope-list]
```

Each tree must contain `drivers/gpu/drm/amd/...`. A FreeBSD `drm-kmod`
checkout works directly. An upstream Linux tree can be exported with
`git archive <ref> drivers/gpu/drm/amd | tar x -C <dir>`.

Output is `<changed-lines> <path>` sorted descending; a path present only in
treeA is reported as `ONLY-A <path>`, one present only in treeB as `ONLY-B <path>`.

## `fetch-scope-commits.sh`

Lists the upstream Linux commit subjects that touch the scoped paths inside a
date window, so a line count becomes a named, attributable candidate.

```
./fetch-scope-commits.sh <since> <until> [output-file]
```

Timestamps are ISO-8601, e.g. `2025-03-25T00:00:00Z`. Needs `gh` with read
access to the public GitHub API. Output lines are
`<sha12> <date> <scoped-paths, comma-separated> <subject>`, one line per commit, sorted.

The two windows used for the delta list were 6.12.110 -> 6.14 (200 commits)
and 6.14 -> master (759 commits).

## Reproducing the delta list

The trees used, and where they came from:

| Label | Source |
|---|---|
| `up-6.12.110` | upstream Linux `v6.12.110` (gregkh/linux, 2026-09-14) |
| `up-v6.14` | upstream Linux `v6.14` (2025-03-24) |
| `up-master` | upstream Linux `master`, 19cc08c1a6a6 (2026-11-30, 7.4-rc5) |
| `drm-v6.12.110_2` | freebsd/drm-kmod tag `drm_v6.12.110_2` |
| `drm-v6.14` | freebsd/drm-kmod tag `drm_v6.14` |
| `master` | freebsd/drm-kmod branch `master` |

Then:

```
sh strix-delta-scan.sh up-6.12.110 up-v6.14
sh strix-delta-scan.sh up-v6.14 up-master
sh fetch-scope-commits.sh 2024-11-18T00:00:00Z 2025-03-25T00:00:00Z w1.txt
sh fetch-scope-commits.sh 2025-03-25T00:00:00Z 2026-12-01T00:00:00Z w2.txt
```

Note that the FreeBSD port's `master` branch is not an upstream branch: it is
`drm_v6.14` plus the FreeBSD port commits.

## Tests

`sh tests/test-tools.sh` runs happy-path and error-path cases for both
scripts (diff counts, one-sided files, exclusions, merged commit rows with a
fake `gh`; usage errors, missing manifest, bad tree, missing `gh`, API failure
leaving the old output untouched, a `dir/*` manifest entry reaching `gh`).
Scratch is a `mktemp -d` directory, so `TMPDIR` decides where it goes.
