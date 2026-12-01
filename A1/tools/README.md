# kmod-symbols.sh, strix-objects.sh and summarize-build-log.sh

Three small checkers for a built drm-kmod:

- `kmod-symbols.sh` checks that every undefined symbol of a kernel module can
  be resolved, and diffs two modules' undefined-symbol sets.
- `strix-objects.sh` checks that a build's object tree holds the objects the
  Strix Point IP blocks need.
- `summarize-build-log.sh` reduces a build log to the lines that say whether
  the build worked.

Part of the amdgpu Strix Point work package A1.

## kmod-symbols.sh

## What it does

    kmod-symbols.sh check <module.ko> <kernel-binary> <resolver-dir> [<resolver.ko> ...]
    kmod-symbols.sh diff  <module-a.ko> <module-b.ko>

`check` prints the undefined symbols of the module that nothing can resolve.
A module is loadable only when that list is empty. It prints the count of
undefined symbols, how many resolve, how many do not, and names the ones that
do not.

`diff` prints the symbols undefined in A but not in B, the symbols undefined in
B but not in A, and how many are in both.

Exit status: 0 on success, 1 on a usage or tool error, 2 (from `check`) when an
unresolved symbol is found.

## The resolver model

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

## Why it is built this way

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

## What it does not do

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

## Requirements

`nm` and `sort`/`comm` (the base system tools). Tested on FreeBSD 16.0-CURRENT
with the elftoolchain `nm`.

## Example

Check a freshly built amdgpu.ko against the kernel it will be loaded into:

    sh kmod-symbols.sh check \
        obj/.../amd/amdgpu/amdgpu.ko \
        <kernel-dir>/kernel \
        <module-dir>

Diff a new build against the one already running:

    sh kmod-symbols.sh diff obj/.../amdgpu.ko <test-kernel-dir>/amdgpu.ko

## strix-objects.sh

    strix-objects.sh <object-dir> [<object-dir> ...]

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

    sh strix-objects.sh <object-dir>

## summarize-build-log.sh

    summarize-build-log.sh <build.log>

A drm-kmod build log is mostly compiler command lines: megabytes of it, and
none of it evidence. This prints what is evidence - the log size, every
compile diagnostic (`error:` and `warning:`, with the compiler command lines
filtered out), the modules produced, and the exit status - so the result can
be kept in a repository instead of the raw log.

    sh summarize-build-log.sh <build.log>

Used to make the summaries in A1/logs/.

## Requirements

`nm`, `find`, `sort`, `comm` and `grep` (the base system tools). Tested on
FreeBSD 16.0-CURRENT with the elftoolchain `nm`.

## test-tools.sh

Positive and negative tests for the three tools above. Run `sh A1/tools/test-tools.sh`;
it needs cc and nm and uses the repository tmp/ directory unless TMPDIR is set.
