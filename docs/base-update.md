# Base update to drm_v6.12.110_2 and amd64 build-only of the Strix IP blocks

Scope and done-when come from section 8 of [plan.md](plan.md).

Everything here was produced by reading and building. Nothing was loaded, no
module was attached, no kernel was rebooted, no package was installed.

## What was done

1. Read the upstream delta from drm_v6.12.110_1 to drm_v6.12.110_2 (7 commits,
   19 files) and recorded what each change means for the Strix work.
2. Bumped the overlay pin from drm_v6.12.110_1 to drm_v6.12.110_2 in
   cloudbsd-ports-overlay (graphics/drm-612-kmod), with the new distinfo.
3. Confirmed the four overlay patches still apply to the _2 tree.
4. Built drm-kmod _2 for amd64 on an amd64 builder, with the Strix IP
   objects in the build, and did not load it.
5. Built drm-kmod _2 for arm64 on the RX 7600 host, with the same overlay
   patches plus the arm64 DC_FP patch.
6. Checked both builds for unresolved symbols and recorded the symbol diff
   against the arm64 RX 7600 build.

## Done-when status

| Done-when item (plan.md section 8) | Status | Where the evidence is |
|---|---|---|
| Both builds link with zero unresolved symbols outside the kernel/linuxkpi export set | met | this document, "Unresolved symbols" |
| The symbol diff is recorded | met | this document, "Symbol diff" |
| The overlay patches still apply to _2 | met | this document, "Overlay patches against _2" |
| The arm64 build's object list contains amdgpu_acpi.o and the dcn35/dcn351 objects (checked by a grep that fails if they are absent) | met | this document, "Strix IP objects in the build" |
| The RX 7600 attaches and modesets on the arm64 build host with the _2 arm64 build | NOT met | see "What is left" in this document |

The last item is not met, and the reason is stated in this document: it needs a
kernel module load on the shared host, which needs the owner of the shared arm64 build host to approve; the next step is that load and an attach check.

## Findings

Every command output below was produced on the hosts named. Nothing was loaded,
no module was attached, no kernel was rebooted, no package was installed.

---

## 1. The upstream delta, drm_v6.12.110_1 -> drm_v6.12.110_2

Read with the GitHub compare API (no tree fetched for the reading):

    https://api.github.com/repos/freebsd/drm-kmod/compare/drm_v6.12.110_1...drm_v6.12.110_2

    status ahead  ahead_by 7  behind_by 0  files 19

Seven commits, all FreeBSD-side or generic DRM, none of them Strix-specific:

| Commit | Subject | What it means for this work |
|---|---|---|
| 5a12132886cc | amdgpu: Reserve VRAM through the end of the EFI framebuffer | Touches the APU VRAM carve-out (docs/plan.md section 5). On Strix the iGPU has no PCIe VRAM; this changes how much VRAM amdgpu reserves when an EFI framebuffer is live. Relevant to B2, and to any laptop boot that comes up on the firmware framebuffer. |
| 6fab85dd330c | amdgpu: Refuse to attach a GPU that was used and would not be reset | FreeBSD-only. Records in the kernel environment that a device was used, and refuses a second attach unless the ASIC resets on init. `hw.amdgpu.allow_reload=1` overrides. This is a behaviour change for the RX 7600 seat: a second kldload now fails cleanly instead of hanging. Relevant to C3/C7 and to any reload test. |
| 76da87ee14ff | amdgpu: Keep the MMIO mapped until amdgpu_device_fini_sw() on FreeBSD | FreeBSD-only teardown fix (kldunload path). Relevant to the reload tests in C3/C7. |
| 4966bf5974e9 | drm: Free the managed memory with the type it was allocated with | Generic DRM fix. No Strix-specific effect. |
| b460d7394b31 | Use LINUXKPI_GENSRC in SRCS | Build-system change: 12 Makefiles now pull in `${LINUXKPI_GENSRCS}` instead of listing `device_if.h` and friends by hand. This is what makes the tree build against a kernel whose `conf/kmod.mk` defines `LINUXKPI_GENSRCS` (FreeBSD CURRENT does; see section 4). It is the only change in the delta that touches the build system. |
| 22c319908f2a | i915: Invalidate the GGTT entries when tearing down the GGTT | i915 only. Not in the Strix path. |
| 8c9762d69945 | i915: Release the sysfs objects of the engines at teardown | i915 only. Not in the Strix path. |

### The delta adds five new kernel symbols to amdgpu.ko

Cross-checked against the compare patch text: the new undefined symbols come
from exactly two upstream changes.

| Symbol | Introduced by | Note |
|---|---|---|
| `testenv` | amdgpu: Refuse to attach a GPU that was used and would not be reset | reads `hw.amdgpu.allow_reload` and `hw.amdgpu.used.<pci>` |
| `kern_setenv` | same commit | writes `hw.amdgpu.used.<pci>` |
| `preload_kmdp`, `preload_search_info` | amdgpu: Reserve VRAM through the end of the EFI framebuffer | locates the EFI framebuffer in the preloaded kernel metadata |
| `kobj_error_method` | (linker/loader plumbing that comes with the above) | |

All five resolve on both architectures; they are in the kernel's dynamic symbol
table. See section 5.

### Licensing note

Only the MIT-headed amdgpu files were read for this delta (`amdgpu.h`,
`amdgpu_device.c`, `amdgpu_drv.c`, `amdgpu_gmc.c` carry the MIT permission
notice). `drm_managed.c` and the i915 files were not opened. No Linux core
source and no nouveau source was read.

---

## 2. The overlay pin bump

The pin lives in the ports overlay, not in this repository:
`cloudbsd-ports-overlay` -> `graphics/drm-612-kmod/Makefile.version`.

Before:

    DRM_KMOD_DISTVERSION=	6.12.110
    DRM_KMOD_GH_TAGNAME=	drm_v6.12.110_1

After:

    DRM_KMOD_DISTVERSION=	6.12.110
    DRM_KMOD_GH_TAGNAME=	drm_v6.12.110_2

The distribution version does not move: upstream kept it at 6.12.110 and only
re-cut the tag. So `DISTVERSION` is unchanged and `PORTREVISION` was bumped
from 4 to 5 in the overlay's `graphics/drm-612-kmod/Makefile`.

### The new distinfo

The port fetches `https://github.com/freebsd/drm-kmod/archive/<tag>.tar.gz`.
Both distfiles were fetched and hashed here:

    drm_v6.12.110_1.tar.gz
      sha256 9c99c05c3269271ca6ea19ccdca53b27517b1d6b679065fc5c3dfc2682ddfaef
      size   44087047
    drm_v6.12.110_2.tar.gz
      sha256 98c01b3989308c59cb8dce8bb45ce01ec32e8276482ec92740d1485414062092
      size   44086830

The _1 hash was checked against the distinfo already in the overlay
(`SHA256 (freebsd-drm-kmod-6.12.110-drm_v6.12.110_1_GH0.tar.gz) =
9c99c05c3269271ca6ea19ccdca53b27517b1d6b679065fc5c3dfc2682ddfaef`) and matches
exactly. That confirms the fetch method used here is the one the port uses,
so the _2 hash above is the value the port needs.

The new distinfo:

    TIMESTAMP = 1795005088
    SHA256 (freebsd-drm-kmod-6.12.110-drm_v6.12.110_2_GH0.tar.gz) = 98c01b3989308c59cb8dce8bb45ce01ec32e8276482ec92740d1485414062092
    SIZE (freebsd-drm-kmod-6.12.110-drm_v6.12.110_2_GH0.tar.gz) = 44086830

`TIMESTAMP` is the committer date of the tag commit
(5a12132886cc17b8180532b0dcc94ca64694a8b7, 2026-11-18T12:31:28Z).

`LINUXKPI_VERSION_NUMBER` is 61200 in both tags, so the linuxkpi ABI version
does not move with the bump.

### The aarch64 support the overlay does not have yet

plan.md section 2 says "drm-612-kmod is ONLY_FOR_ARCHS=amd64 in the stock ports;
our overlay adds aarch64". The second half is not true of the overlay
repository as it stands.

Checked in `cloudbsd-ports-overlay`:

    $ grep -rn aarch64 graphics/drm-612-kmod/ graphics/drm-kmod/
    (nothing)
    $ git log --all --oneline -- graphics/drm-612-kmod/
    e94db26 Merge pull request #106 from cloudbsdorg/flint/aeolus-site-comment-1430
    $ git show e94db26:graphics/drm-612-kmod/Makefile | grep -A2 ONLY_FOR_ARCHS
    ONLY_FOR_ARCHS=	amd64
    ONLY_FOR_ARCHS_REASON=	the new KMS components are only supported on amd64

The overlay's `graphics/drm-612-kmod/Makefile` still says amd64 only, on every
branch. The aarch64 change exists, but only as a local patch file in the RX
7600 work tree, `b1-ports-overlay.diff`, which:

- widens `ONLY_FOR_ARCHS` to `aarch64 amd64` for `graphics/drm-612-kmod` and
  for `graphics/drm-kmod`, and widens `_DRM_ARCHS` with it;
- comments out `i915kms.ko` in the package plist on aarch64, because i915 is
  an amd64/i386 module (the drm-kmod Makefile only adds i915 to DEFAULT_KMODS
  for those two).

This matters because the base update asks for an arm64 build, and the arm64 build
here was therefore done from the source tree with the patches applied by hand,
not through the port. The tree builds and links cleanly for arm64 (section 4),
so the source is sound; what is missing is the packaging side.

Nothing in this change touches the overlay repository. The overlay change this update
needs is the pin bump of section 2, and it should carry the `b1-ports-overlay`
aarch64 change with it, or the two land out of order and the aarch64 package
is still not buildable from the overlay.

---

## 3. Overlay patches against _2

The four overlay patches in `graphics/drm-612-kmod/files/` were applied to a
fresh _2 tree with `patch -p0` (the strip level the port uses):

    === patch-drivers_gpu_drm_amd_amdgpu_amdgpu.h ===
    Hunk #1 succeeded at 196.
    === patch-drivers_gpu_drm_amd_amdgpu_amdgpu__device.c ===
    Hunk #1 succeeded at 1812.
    Hunk #2 succeeded at 1844.
    Hunk #3 succeeded at 1897.
    Hunk #4 succeeded at 2742.
    Hunk #5 succeeded at 2806.
    Hunk #6 succeeded at 2829.
    Hunk #7 succeeded at 2967.
    Hunk #8 succeeded at 6255 (offset 35 lines).
    Hunk #9 succeeded at 6264 (offset 35 lines).
    === patch-drivers_gpu_drm_amd_amdgpu_amdgpu__drv.c ===
    Hunk #1 succeeded at 205 (offset 37 lines).
    Hunk #2 succeeded at 532 (offset 37 lines).
    === patch-drivers_gpu_drm_amd_amdgpu_amdgpu__psp.c ===
    Hunk #1 succeeded at 573.
    Hunk #2 succeeded at 592.

All four apply. The offsets in `amdgpu_device.c` and `amdgpu_drv.c` are the
upstream `__FreeBSD__` blocks added between the tags; no hunk failed and no
fuzz was needed.

The three arm64-only patches used by the RX 7600 build were checked the same
way:

    === patch-dcn32-patch-dpm-table-fp.diff ===
    Hunk #1 succeeded at 1066.
    === patch-dcn321-dml-init-fp.diff ===
    Hunk #1 succeeded at 1858.
    === b3-dc-fp-aarch64.diff ===   (git-format diff, -p1)
    Hunk #1 succeeded at 1742 (offset 1 line).
    Hunk #1 succeeded at 56.

The `b3` patch is the one that turns on `DRM_AMD_DC_FP` for aarch64 and gives
the aarch64 build its FP compile flags. It still applies.

---

## 4. The builds

The paths below are given as symbols, because the host-local paths are not
stable and are not something a tracked file should carry. Each symbol is
defined once, at its first use.

| Symbol | What it is |
|---|---|
| `$SRC_AMD64` | the amd64 kernel source tree on the amd64 builder, which carries `compat/linuxkpi` and a `conf/kmod.mk` that defines `LINUXKPI_GENSRCS` |
| `$KERN_AMD64` | the built amd64 kernel directory matching `$SRC_AMD64`, holding the `kernel` binary |
| `$SRC_ARM64` | the arm64 kernel source tree on the arm64 build host, the one the running kernel was built from |
| `$KERN_ARM64` | the built arm64 kernel directory matching `$SRC_ARM64` |
| `$OBJ_AMD64`, `$OBJ_ARM64` | the `MAKEOBJDIRPREFIX` of each build, where the object files land |

### amd64, on the amd64 builder

The amd64 builder is FreeBSD 16.0-CURRENT amd64, 64 CPUs, idle. The `LINUXKPI_GENSRCS`
in its `conf/kmod.mk` is what the _2 build-system change needs.

    make SYSDIR=$SRC_AMD64 \
         MAKEOBJDIRPREFIX=$OBJ_AMD64 \
         WITHOUT_CTF=yes DEBUG_FLAGS= \
         KERNBUILDDIR=$KERN_AMD64 \
         -j32 all

Result: `ALL_EXIT=0`. Built modules:

    amd/amdgpu/amdgpu.ko   drm/drm.ko   ttm/ttm.ko   dmabuf/dmabuf.ko
    radeon/radeonkms.ko   i915/i915kms.ko

The amd64 builder has no display-class device at all (`pciconf -lv` reports 0), which
is why the build could not be load-tested there; this is the same gap plan.md
section 7 records ("any amd64 host with an AMD GPU: OPEN, none were
enumerated").

### The same build through the ports framework

Stronger than a tree build: the overlay change of section 2 was applied to a
copy of the port and the port was built through the ports framework on the same
host, with the port's own distfile fetch and checksum check.

The port resolved to the new tag:

    dp_MASTER_SITES_DEFAULT=https://codeload.github.com/freebsd/drm-kmod/tar.gz/drm_v6.12.110_2?dummy=/
    dp_DISTINFO_FILE=.../distinfo
    do-fetch.sh 'freebsd-drm-kmod-6.12.110-drm_v6.12.110_2_GH0.tar.gz'

Fetching with the port's own master site URL gave a file whose hash and size
are the ones written into the new distinfo:

    SHA256 (fetch.out) = 98c01b3989308c59cb8dce8bb45ce01ec32e8276482ec92740d1485414062092
    size               = 44086830

    expected from distinfo:
    SHA256 (freebsd-drm-kmod-6.12.110-drm_v6.12.110_2_GH0.tar.gz) = 98c01b3989308c59cb8dce8bb45ce01ec32e8276482ec92740d1485414062092
    SIZE (freebsd-drm-kmod-6.12.110-drm_v6.12.110_2_GH0.tar.gz) = 44086830

The port build then succeeded (`PORT_EXIT=0`) and staged the package
`drm-612-kmod-6.12.110.1600026_1` with all six modules. The port-built
modules were checked for unresolved symbols as well; all six are clean:

    amdgpu       unresolved: 0
    drm          unresolved: 0
    ttm          unresolved: 0
    dmabuf       unresolved: 0
    radeonkms    unresolved: 0
    i915kms      unresolved: 0

So the base bump is good all the way through the packaging path, not only as a
source tree.

The package was staged, not installed: nothing was installed on the host.

### arm64, on the arm64 build host

The arm64 build host is the RX 7600 host, arm64, 128 CPUs. The build used the same kernel
source tree the running kernel was built from, so the module matches the kernel
it will eventually be loaded into:

    make SYSDIR=$SRC_ARM64 \
         MAKEOBJDIRPREFIX=$OBJ_ARM64 \
         WITHOUT_CTF=yes DEBUG_FLAGS= \
         KERNBUILDDIR=$KERN_ARM64 \
         -j64 all

Result: `ALL_EXIT=0`. Built modules:

    amd/amdgpu/amdgpu.ko   drm/drm.ko   ttm/ttm.ko   dmabuf/dmabuf.ko
    radeon/radeonkms.ko

The arm64 tree carries the overlay's four patches plus the three arm64-only
patches listed in section 3.

### Strix IP objects in the build

Checked with `tools/strix-objects.sh`, which searches an object tree and
exits nonzero when any required object is absent. Both builds pass:

    $ sh strix-objects.sh <object-dir>
    present  amdgpu_acpi.o
    present  dcn35_resource.o
    present  dcn351_resource.o
    present  dml2_wrapper.o
    present  gfx_v11_0.o
    present  mes_v11_0.o
    present  psp_v13_0.o
    present  sdma_v6_0.o
    present  smu_v14_0_0_ppt.o
    present  vcn_v4_0_5.o
    present  vpe_v6_1.o
    all required objects present

The check was proved falsifiable: pointed at an empty directory it reports all
eleven objects missing and exits 2.

`amdgpu_acpi.o` is the one the done-when names explicitly: it exists on amd64
because `kconfig.mk` sets `ACPI` for amd64 and for aarch64, and
`amd/amdgpu/Makefile` builds `amdgpu_acpi.c` when `KCONFIG` has `ACPI*`.

The Strix IP version tables are in the linked module. From the arm64
`amdgpu.ko` symbol table:

    soc21_common_ip_block        D   (soc21 common block, GC 11.5.0/1/2)
    gfxhub_v11_5_0_funcs         D
    mes_v11_0_funcs              D
    dcn35 / dcn351 clk manager and resource tables
    dcn351_funcs                 d
    dcn35_funcs                  d

So the Strix path is not merely compiling, it is in the linked object.

---

## 5. Unresolved symbols

`tools/kmod-symbols.sh` (see `tools/README.md`) checks that every
undefined symbol of a module can be resolved, and diffs two modules' undefined
sets.

The resolver model is: the kernel binary's dynamic symbols (what `kldsym(8)`
publishes to modules), plus the exported symbols of the sibling modules that
will be loaded with it, plus `__this_linker_file`, which the loader resolves
itself (`sys/kern/kern_linker.c`, `linker_file_lookup_symbol`).

The model was validated against the module that is loaded and running on
the arm64 build host right now, the amdgpu.ko in the RX 7600 test kernel directory, which is
the known-good answer:

    undefined symbols: 725
    resolvable: 725
    unresolved: 0

### amd64 build

    === amd/amdgpu/amdgpu.ko ===
    undefined symbols: 745
    resolvable: 745
    unresolved: 0
    === drm/drm.ko ===
    undefined symbols: 378
    resolvable: 378
    unresolved: 0
    === ttm/ttm.ko ===
    undefined symbols: 128
    resolvable: 128
    unresolved: 0
    === dmabuf/dmabuf.ko ===
    undefined symbols: 85
    resolvable: 85
    unresolved: 0
    === radeon/radeonkms.ko ===
    undefined symbols: 383
    resolvable: 383
    unresolved: 0
    === i915/i915kms.ko ===
    undefined symbols: 935
    resolvable: 935
    unresolved: 0

### arm64 build

    === amd/amdgpu/amdgpu.ko ===
    undefined symbols: 730
    resolvable: 730
    unresolved: 0
    === drm/drm.ko ===
    undefined symbols: 359
    resolvable: 359
    unresolved: 0
    === ttm/ttm.ko ===
    undefined symbols: 119
    resolvable: 119
    unresolved: 0
    === dmabuf/dmabuf.ko ===
    undefined symbols: 79
    resolvable: 79
    unresolved: 0
    === radeon/radeonkms.ko ===
    undefined symbols: 376
    resolvable: 376
    unresolved: 0

Both builds link with zero unresolved symbols outside the kernel/linuxkpi
export set.

One thing worth recording, because it is easy to get wrong: the LinuxKPI
compatibility layer on FreeBSD CURRENT is a *module* (`linuxkpi.ko`), not part
of the kernel binary, and the pieces it stands on are modules too
(`lindebugfs.ko` for the debugfs entry points, `linuxkpi_hdmi.ko` and
`linuxkpi_video.ko` for the HDMI helpers). A check that looks only at the
kernel binary reports 10-14 false "unresolved" symbols on every DRM module.
Those are the ones seen in an earlier run of the tool before the resolver set
was corrected.

---

## 6. Symbol diff

Two diffs, both recorded because the done-when asks for the diff against the
arm64 RX 7600 build.

### amd64 _2 against the arm64 RX 7600 build (_1)

    only in the amd64 _2 module:
      __cpu_data
      __start_set_modmetadata_set
      __start_set_sysctl_set
      __start_set_sysinit_set
      __start_set_sysuninit_set
      __stop_set_modmetadata_set
      __stop_set_sysctl_set
      __stop_set_sysinit_set
      __stop_set_sysuninit_set
      cpu_feature2
      dmaplimit
      drm_compat_ioctl
      kern_setenv
      kobj_error_method
      kva_layout
      lkpi_xen_initial_domain
      mp_ncores
      pmap_change_attr
      preload_kmdp
      preload_search_info
      testenv
    only in the arm64 RX 7600 build (_1):
      lse_supported
    in both: 724

Every difference here is architecture, not version: the `__start_set_*` /
`__stop_set_*` pairs and `__cpu_data`, `cpu_feature2`, `dmaplimit`,
`kva_layout`, `mp_ncores`, `pmap_change_attr`, `lkpi_xen_initial_domain` are
per-architecture kernel plumbing, and `lse_supported` is an arm64-only kernel
symbol (ARMv8.1 LSE atomics). The five version-driven additions are the ones
identified in section 1.

### arm64 _2 against the arm64 RX 7600 build (_1)

    only in the arm64 _2 module:
      kern_setenv
      kobj_error_method
      preload_kmdp
      preload_search_info
      testenv
    only in the arm64 RX 7600 build (_1):
      (none)
    in both: 725

This is the clean form of the same result: with the architecture held
constant, the _1 -> _2 bump adds exactly five symbols to amdgpu.ko and
removes none. None of the five is Strix-specific; they are the FreeBSD
"refuse to attach a used GPU" change and the EFI-framebuffer VRAM reservation.

---

## 7. The logs

A drm-kmod build log is megabytes of compiler command lines. The raw logs
(8 MB each) stay on the build hosts; what is kept here is the summary, made by
`tools/summarize-build-log.sh`:

| File | What it summarises |
|---|---|
| `build-evidence/amd64-build-summary.txt` | the amd64 tree build |
| `build-evidence/amd64-port-build-summary.txt` | the same, through the ports framework |
| `build-evidence/arm64-build-summary.txt` | the arm64 tree build |

The summaries carry the exit status, the modules produced, and every compile
diagnostic. There are none in either architecture except five
`ld: warning: -z norelro ignored` lines in the arm64 link, which the linker
emits for the module link and which are benign.

---

## 8. What is left

### The RX 7600 attach-and-modeset run (the done-when item not met)

Section 8 of plan.md also asks that the RX 7600 attaches and modesets on the arm64 build host
with the _2 arm64 build. That was not done, because it needs a kernel module
load on the shared host, which needs the owner of the shared arm64 build host to approve; the next step is that load and an attach check.

The module is built and its symbols all resolve, so the load is expected to
succeed; but "expected" is not "observed", and this document does not claim it.

The procedure, for a round that may load modules, is in the RX 7600 work
tree's REPRODUCE.md: boot the test kernel once (the build falls back to the
stock kernel on the next reboot), then load the stack and check
`ls /dev/dri` and the dmesg for `DCN 3.2.1` and `HDMI-A-1`. The module to
load is the one built here.

One caution for whoever runs it: the _2 tree contains the upstream change
"amdgpu: Refuse to attach a GPU that was used and would not be reset". On the
RX 7600 that means a second attach after the GPU has been used is refused
unless the ASIC resets on init; `hw.amdgpu.allow_reload=1` in the kernel
environment overrides it. Expect a clean refusal rather than the old hang.

### The overlay PR

The pin bump is in the ports overlay repository, not in this one. It is
recorded in section 2 and needs a pull request against
`cloudbsd-ports-overlay` to land.

### Not attempted

- The amd64 build was not load-tested: no amd64 host has an AMD GPU
  (the amd64 builder has no display device at all), and the Strix laptop is not
  reachable.
- The firmware set was not checked against the _2 tree. The driver requests
  firmware by name and the names did not change between the tags, so the
  existing firmware snapshot applies unchanged; the firmware fetch tool owns the firmware manifest.
