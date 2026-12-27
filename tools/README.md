# Tools

Helper scripts for the Strix Point (Radeon 890M) work. Each is a POSIX sh
script, BSD-2-Clause. Only `strix-amdgpu` (and the `install.sh` that runs it) loads a module or installs anything.
Run them from the repository root as `sh tools/<name>`; the tests are in
`tests/` (see the last section).

| Tool | What it is for |
|---|---|
| `strix-amdgpu` | the installed tool: status, load, firmware, uninstall (see `man strix-amdgpu`) |
| `lib/`, `providers/` | shared shell functions and the pluggable providers (pci, kernel, id, firmware fetch, module build, load, panel) behind the tool; the real ones ship; mock and fixture variants live in `tests/providers` and are never installed |
| `build.sh` | assemble the package tree and a mock release directory from this checkout |
| `mkfw.sh` | write the stand-in firmware files and manifest lines the mock release uses |
| `gen-manifest.sh` | write the firmware lines of the manifest (names, sizes, sha256, the upstream revision) from the real files at a pinned linux-firmware revision; never typed by hand |
| `preflight.sh` | say what this checkout needs (`--json` for machines) |
| `arch.sh` | print the architecture to build and test for (`amd64` or `arm64`): the one definition behind `make arch`, `make build` and `make test` |
| `kmod-symbols.sh` | check that a kernel module's undefined symbols all resolve; diff two modules |
| `strix-objects.sh` | check that a build holds the objects the Strix Point IP blocks need |
| `dcfpcheck` | check that floating-point and SIMD code in built objects is entered only inside DC_FP_START/DC_FP_END (`--json`; amd64 and arm64; see `man dcfpcheck`) |
| `summarize-build-log.sh` | reduce a build log to its exit status, modules and diagnostics |
| `strix-delta-scan.sh` | rank the scoped amdgpu files that differ between two source trees |
| `fetch-scope-commits.sh` | list upstream commit subjects touching the scope in a date window |
| `gpuprobe/` | the AMD provider for the shared GPU provider registry (`providers/amd.py`, flag index in `data/amd/flags.tsv`). It reads `firmware/devices.manifest`, so a new chip is a manifest entry and no code. It is dropped into the shared `gpuprobe` package beside the other vendors and needs one import line there, plus a copy of the manifest at `data/amd/devices.manifest` (or `STRIX_MANIFEST`); with no manifest it still imports, registers, and reports "no AMD manifest" for AMD devices. It is not installed by this package |
| `sign-index.sh` | the publish step for the prebuilt index: sign `DIR/index` into `DIR/index.sig` with the Strix signing key (read in place from its root-only store, refused unless owned by root and mode 600 or 400; an index over 65536 bytes or with a line that is not `module ARCH K IDENT SIZE SHA256 FILE` is refused too; a symbolic link at `index.sig` or an existing `index.sig.new` is refused, the temporary file has a random name made with `mktemp`, and the shipped key's pinned fingerprint is compared before signing. Test hook: `STRIX_TEST_HARNESS=1` run by a non-root user lets the key be owned by that user, so the suite can use a scratch key; root is unaffected) and verify it against the shipped `firmware/prebuilt.pub` before leaving it (the key's SHA-256 fingerprint is in the man page); run through `doas`, or `make sign-index INDEX_DIR=dir` |
| `scope.manifest` | the path scope the two delta tools read |

## strix-amdgpu, build.sh, mkfw.sh, preflight.sh

`strix-amdgpu` is the tool the installer puts in `/usr/local/sbin`; its
commands, settings and exit statuses are in `man/strix-amdgpu.8`. Its
hardware-facing steps go through the scripts in `providers/` (named
`<kind>.<variant>.sh`), so a test-only fixture or mock variant (kept in `tests/providers`, selectable only by the test harness) replaces the real one
without changing the tool; `lib/lib.sh` holds the shared functions and `lib/archive.sh` the archive-name check and the capped download that both the tool and `install.sh` use (the build inlines it into `install.sh`).

    sh tools/build.sh VERSION BUILDDIR URL [arch:K:ident ...]   # or: make build
    sh tools/mkfw.sh files DIR | manifest
    sh tools/preflight.sh [--json] --purpose tool               # or: make preflight

`build.sh` writes `BUILDDIR/stage` (the package tree) and `BUILDDIR/server` (the
release directory the installer downloads, with mock modules and stand-in
firmware). `mkfw.sh` writes synthetic stand-in files: they are not firmware.
## gen-manifest.sh

    sh tools/gen-manifest.sh --commit SHA [--manifest FILE] [--url-template URL] [--from-dir DIR] [--out FILE]   # or: make manifest COMMIT=SHA

The file names come from the manifest given (default `firmware/devices.manifest`). Each file is downloaded from the URL
template (`@COMMIT@` and `@NAME@`; default the upstream linux-firmware tree) or read from `--from-dir`; its size and sha256
are written, with the `revision` and `fwsource` lines. A template without `@COMMIT@` (or without `@NAME@`) in the part before any `#` is refused with exit status 2: the files fetched would not be the ones at the pinned revision. A required file that cannot be had fails the run and nothing is written;
an optional file the source lacks is left out and reported. Fetched files are deleted. Exit status: 0, 1 (a file is missing), 2 (usage).

`arch.sh` takes the architecture from its argument, then `ARCH`, then this machine, and refuses anything but amd64 and arm64 (Linux spellings x86_64 and aarch64 are accepted). `preflight.sh` lists what is present and missing and exits nonzero when
something is missing.

## kmod-symbols.sh

### What it does

    sh tools/kmod-symbols.sh check <module.ko> <kernel-binary> <resolver-dir> [<resolver.ko> ...]
    sh tools/kmod-symbols.sh diff  <module-a.ko> <module-b.ko>

`check` prints the undefined symbols of the module that nothing can resolve.
A module is loadable only when that list is empty. It prints the count of
undefined symbols, how many resolve, how many do not, and names the ones that
do not.

`diff` prints the symbols undefined in A but not in B, the symbols undefined in
B but not in A, and how many are in both.

Exit status: 0 on success, 1 on a usage or tool error, 2 (from `check`) when an
unresolved symbol is found.

### The resolver model

The loader resolves an undefined symbol of a module from three places, and the
tool models all three:

1. **The kernel binary's dynamic symbols.** `nm -D` on the kernel gives what
   `kldsym(8)` publishes to modules.

2. **The exported symbols of the modules loaded alongside it.** On FreeBSD
   CURRENT the LinuxKPI compatibility layer is itself a module
   (`linuxkpi.ko`), and the pieces it stands on are modules too
   (`lindebugfs.ko` for the debugfs entry points, `linuxkpi_hdmi.ko` and
   `linuxkpi_video.ko` for the HDMI helpers). This is why a DRM module on
   CURRENT references `debugfs_create_dir` and `hdmi_avi_infoframe_pack` even
   though neither is in the kernel binary.

3. **`__this_linker_file`.** A pseudo-symbol with no definition anywhere. The
   loader resolves it itself in `sys/kern/kern_linker.c`
   (`linker_file_lookup_symbol`); LinuxKPI uses it to populate `THIS_MODULE`.

The resolver directory is scanned for `*.ko`, and any extra files named on the
command line are added to the same set.

### Why it is built this way

A first version of this tool took the resolver set from the kernel binary's
full symbol table and reported 14 "unresolved" symbols on the RX 7600's
amdgpu.ko. That module is loaded and running, so those 14 were a false
result: the model was wrong, not the module. Reading the loader source and
the LinuxKPI module layout produced the model above.

The tool was then validated against that same known-good module, which is the
only honest way to trust a checker:

    $ sh kmod-symbols.sh check <test-kernel-dir>/amdgpu.ko \
        <arm64-kernel-dir>/kernel <test-kernel-module-dir>
    undefined symbols: 725
    resolvable: 725
    unresolved: 0

### What it does not do

- It does not load the module, and it does not prove the module will attach to
  any device. It proves only that every symbol it needs has a definition
  somewhere the loader will look.
- It does not check the module against a *particular* kernel build's symbol
  set beyond the binary it is given; point it at the kernel the module is
  meant for.
- The resolver directory is scanned in full. Point it at a directory holding
  the modules that will actually be loaded with the module under test, not at
  a directory holding unrelated ones: a stale `drm.ko` there would satisfy
  symbols the real `drm.ko` does not.

### Requirements

`nm` and `sort`/`comm` (the base system tools). Tested on FreeBSD 16.0-CURRENT
with the elftoolchain `nm`.

### Example

Check a freshly built amdgpu.ko against the kernel it will be loaded into:

    sh tools/kmod-symbols.sh check \
        obj/.../amd/amdgpu/amdgpu.ko \
        <kernel-dir>/kernel \
        <module-dir>

Diff a new build against the one already running:

    sh tools/kmod-symbols.sh diff obj/.../amdgpu.ko <test-kernel-dir>/amdgpu.ko

## strix-objects.sh

    sh tools/strix-objects.sh <object-dir> [<object-dir> ...]

Searches an object tree (the `MAKEOBJDIRPREFIX` of a drm-kmod build) for the
object files the Strix Point IP blocks need, and exits nonzero when any of
them is absent:

    amdgpu_acpi.o  dcn35_resource.o  dcn351_resource.o  dml2_wrapper.o
    gfx_v11_0.o  mes_v11_0.o  psp_v13_0.o  sdma_v6_0.o  smu_v14_0_0_ppt.o
    vcn_v4_0_5.o  vpe_v6_1.o

Each object maps to one IP block: GC 11.5.0, MES 11.5, SDMA 6.1, PSP 14.0.0
(running on the v13_0 implementation), SMU 14.0.0, VCN 4.0.5, VPE 6.1, DCN 3.5
and 3.5.1 with the display mode library 2 wrapper, and the ACPI glue.

Exit status: 0 when every object is present, 1 on a usage or tool error, 2
when an object is missing.

The check is proved falsifiable: pointed at an empty directory it reports all
eleven objects missing and exits 2.

    sh tools/strix-objects.sh <object-dir>

## summarize-build-log.sh

    sh tools/summarize-build-log.sh <build.log>

A drm-kmod build log is mostly compiler command lines: megabytes of it, and
none of it evidence. This prints what is evidence - the log size, every
compile diagnostic (`error:` and `warning:`, with the compiler command lines
filtered out), the modules produced, and the exit status - so the result can
be kept in a repository instead of the raw log.

    sh tools/summarize-build-log.sh <build.log>

Used to make the summaries in `docs/build-evidence/`.

### Requirements

`nm`, `find`, `sort`, `comm` and `grep` (the base system tools). Tested on
FreeBSD 16.0-CURRENT with the elftoolchain `nm`.

## strix-delta-scan.sh

Ranks the scoped amdgpu files that differ between two trees, by changed-line
count. The scope is the set of paths the Strix Point (Radeon 890M) actually
executes: GC 11.5, DCN 3.5/3.5.1, SMU 14.0, VCN 4.0.5, VPE 6.1, IPS/PSR/Panel
Replay and the APU suspend path.

```
sh tools/strix-delta-scan.sh <treeA> <treeB> [scope-list]
```

Each tree must contain `drivers/gpu/drm/amd/...`. A FreeBSD `drm-kmod`
checkout works directly. An upstream Linux tree can be exported with
`git archive <ref> drivers/gpu/drm/amd | tar x -C <dir>`.

Output is `<changed-lines> <path>` sorted descending; a path present only in
treeA is reported as `ONLY-A <path>`, one present only in treeB as `ONLY-B <path>`.

## fetch-scope-commits.sh

Lists the upstream Linux commit subjects that touch the scoped paths inside a
date window, so a line count becomes a named, attributable candidate.

```
sh tools/fetch-scope-commits.sh <since> <until> [output-file]
```

Timestamps are ISO-8601, e.g. `2025-03-25T00:00:00Z`. Needs `gh` with read
access to the public GitHub API. Output lines are
`<sha12> <date> <scoped-paths, comma-separated> <subject>`, one line per commit, sorted.

The two windows used for the delta list were 6.12.110 -> 6.14 (200 commits)
and 6.14 -> master (759 commits).

## Reproducing the backport list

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
sh tools/strix-delta-scan.sh up-6.12.110 up-v6.14
sh tools/strix-delta-scan.sh up-v6.14 up-master
sh tools/fetch-scope-commits.sh 2024-11-18T00:00:00Z 2025-03-25T00:00:00Z w1.txt
sh tools/fetch-scope-commits.sh 2025-03-25T00:00:00Z 2026-12-01T00:00:00Z w2.txt
```

Note that the FreeBSD port's `master` branch is not an upstream branch: it is
`drm_v6.14` plus the FreeBSD port commits.

## Tests

`make test` (or `sh tests/run.sh [BUILDDIR]` after `make build`) runs every
test script. `tests/test-package.sh` covers the package, the installer and the
strix-amdgpu tool on mocks (`ARCH=amd64|arm64` picks the kernel fixtures).
`tests/test-build-tools.sh` covers the three build helpers (it needs `cc` and `nm`) and `tests/test-delta-tools.sh`
covers the delta tools with a fake `gh`. Each has positive and negative cases:
good input succeeds, and each error path (usage errors, missing manifest, bad
tree, missing `gh`, API failure leaving the old output untouched, unresolved
or missing objects) is driven and its documented status checked. Scratch
space is a `mktemp -d` directory, so `TMPDIR` decides where it goes.
`tests/test-provider.sh` builds a scratch copy of the shared `gpuprobe` package (path in `GPUPROBE_DIR`, default the sibling `intel-xe` checkout), adds the AMD provider with the one import line, and checks claim, classify and the refusals (missing or malformed manifest, double registration); it says "skipped" when the shared package is absent.

## AMD family table

`sh tools/gen-families.sh --mesa DIR --pci-ids FILE` regenerates
`firmware/families.table` from `firmware/families.seed`, the hwdata PCI names,
the pinned Mesa AMD device and compiler tables, and the Linux firmware names.
The seed records the Mesa revision. The generator checks the source files against
that revision and reports inferred PCI associations. To compare the generated
table in the suite, set `STRIX_MESA_DIR` and optionally `STRIX_TEST_PCI_IDS` to
the recorded hwdata file, then run `make test`.

## dcfpcheck

    python3 tools/dcfpcheck [--json] [--all] [--arch amd64|arm64] [--audited FILE] OBJECT-OR-DIR...    # or: make dcfpcheck OBJDIR=dir

Reads the disassembly (`llvm-objdump`) of the built amdgpu objects of one architecture, finds every function that executes
floating-point or SIMD instructions, and reports each call into such code made outside a DC_FP_START/DC_FP_END region by an object
built without floating-point code. Region depth is followed along every path of a function. Exit status: 0 clean, 1 usage or tool
error, 2 violations. Run it on every base bump, on the amd64 and the arm64 build. Calls through function pointers cannot be
followed; a function whose address is taken in its own object is listed as `indirect` with `--all` (an address another object takes is not seen). `--audited FILE` names calls (one `OBJECT:FUNCTION:CALLEE` per line followed by its reason; the format and the stale-entry note are in `man dcfpcheck`; the table lists them as `audited`) whose callers were checked by hand to hold a region; `tools/dcfp-audited.list` is the list kept for the amdgpu tree. The tests are `tests/test-dcfpcheck.sh`.

What the scan reports on the amdgpu objects of this tree as it stands, before the guard patches for the floating-point calls of dcn32, dcn35, dcn351 and dcn401 are applied: the scan exits 2 on both architectures, because these are real faults and none of them is waived in the audited list.

| Architecture | Reported | Waived by the audited list | Calls |
|---|---|---|---|
| amd64 | 1 | 11 | `dcn32_get_memclk_states_from_smu` in `dcn32_clk_mgr.o` calls `dcn32_patch_dpm_table` |
| arm64 | 13 | 10 | `dml_init_instance` and `dcn_bw_notify_pplib_of_wm_ranges` in `dcn10_hwseq.o`, `dcn10_resource.o`, `dcn201_resource.o`, `dcn20_resource.o`, `dcn21_resource.o`, `dcn301_resource.o`, `dcn302_resource.o` and `dcn303_resource.o`; `dcn401_prepare_mcache_programming` in `dcn401_resource.o`; and the `dml_init_instance` calls of `dcn35_resource_construct` in `dcn35_resource.o` and `dcn351_resource_construct` in `dcn351_resource.o` |

The DCN401 guard covers the DML2.1 mcache call on both architectures. The other guard patches cover the calls listed for dcn32, dcn35 and dcn351 on arm64.
