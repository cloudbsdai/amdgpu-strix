# Radeon RX 9060 XT on the pinned drm-kmod base

The target is the 16 GB Radeon RX 9060 XT, Navi 44, PCI `1002:7590`. The
PCI name also covers other Navi 44 boards. Record the subsystem and revision
and confirm VRAM on the target before judging the run. The package accepts
this ID with `--test-device`. AMD's discovery table on the card is the
authority for IP versions at attach time.

## IP coverage in drm_v6.12.110_2

The base is `5a12132886cc17b8180532b0dcc94ca64694a8b7`, with the archive
size and SHA-256 in [build.pins](../firmware/build.pins). Source paths below
are relative to `drivers/gpu/drm/amd` in that tag. The version association
comes from the hwdata and Mesa checks in the generated family table, the
reported firmware and IP blocks of public Navi 44 runs, and the pinned
driver's selection paths. The target card itself awaits first load.
[Public FreeBSD attach report](https://github.com/freebsd/drm-kmod/issues/501)
[Public Navi 44 display and VCN report](https://github.com/freebsd/drm-kmod/issues/520)

| IP | Expected version | Pinned implementation and status |
|---|---|---|
| PCI | `1002:7590` | `amdgpu/amdgpu_drv.c:2220` supplies the AMD display-class IP-discovery match. |
| Common / memory / interrupts | SOC24, GMC 12.0, IH 7.0 | `amdgpu/amdgpu_discovery.c:1855,1909,1954` registers `soc24`, `gmc_v12_0` and `ih_v7_0`. |
| GC | 12.0.0 (gfx1200) | `amdgpu/amdgpu_discovery.c:2206` selects `gfx_v12_0`. `amdgpu/gfx_v12_0.c:73` declares PFP, ME, MEC, RLC and TOC. |
| SDMA | 7.0.0 | `amdgpu/amdgpu_discovery.c:2260` selects `sdma_v7_0`. `amdgpu/sdma_v7_0.c:46` declares the 7.0.0 image. |
| PSP (MP0) | 14.0.2 | `amdgpu/amdgpu_psp.c:248` selects the shared 14.0 funcs. `amdgpu/psp_v14_0.c:34` declares 14.0.2 SOS and TA. |
| SMU (MP1) | 14.0.2 | `pm/swsmu/amdgpu_smu.c:738` selects the 14.0.2 power table. `pm/swsmu/smu14/smu_v14_0.c:63` declares the matching SMC image. |
| DCN / DMUB | 4.0.1 | `amdgpu/amdgpu_discovery.c:2128` normalizes discovery DCE 4.1.0 to the DC code's 4.0.1. `display/amdgpu_dm/amdgpu_dm.c:156,2091,5393` declares the DMUB image, enables DML2.1 on the DCN 4.0 path, and selects the image. DCN401 and DML2.1 are in `amd/amdgpu/Makefile:33-43,891`. |
| VCN / JPEG | 5.0.0 | `amdgpu/amdgpu_discovery.c:2352` installs both IP blocks. `amdgpu/amdgpu_vcn.c:90` declares the VCN image and `amdgpu/jpeg_v5_0_0.c` implements the JPEG block. Public FreeBSD reports show failures in hardware video decode, so first display output and decode are separate checks. |
| MES | GC 12.0.0 | `amdgpu/amdgpu_discovery.c:2381` installs `mes_v12_0`. `amdgpu/amdgpu_mes.c:1615` selects unified or split firmware; the package pins both forms declared at `amdgpu/mes_v12_0.c:35`. |
| IMU | GC 12.0.0 | `amdgpu/gfx_v12_0.c:5430` sets the dGPU mode and IMU functions; `amdgpu/imu_v12_0.c:35,40` declares and requests the GC 12.0.0 image. |

The pinned tree contains implementations for every block above. Known gaps
include the DCN401 cache programming FP entry, stability fixes published
after the pin and firmware compatibility on real boards. Public reports of
a PSP rejection during SMC loading and VCN timeouts are reasons to capture
both firmware and IP-specific messages. A verified set establishes the
bytes the loader sees.
[PSP rejection](https://github.com/freebsd/drm-kmod/issues/501)
[VCN timeout](https://github.com/freebsd/drm-kmod/issues/520)

## Built firmware and the display FP boundary

FreeBSD LinuxKPI's `linux/module.h:52` defines `MODULE_FIRMWARE` as
empty. Evidence builds retained the expanded declarations in a dedicated
ELF section in eight translation units. Base Clang emitted the same set
of 15 names on both architectures. The release build uses the normal
LinuxKPI macro. The hashes and lengths come from those files at
`139d861f488ee40fdcdf812927dca8463fdee5af`, the existing linux-firmware pin.
`tools/gen-manifest.sh` emitted the line records. The attach-hook branch's
`gpufw convert` emitted the JSON from that same line manifest. When applying
the attach hook, regenerate its JSON from the combined line manifest. The
hook packages the JSON as `share/gpufw/manifests/amdgpu.json`.

`dcn401_prepare_mcache_programming` in
`display/dc/resource/dcn401/dcn401_resource.c:1624` can be reached from core
display state changes via the resource callback
(`display/dc/core/dc.c:1290,1999,3856`). It enters
`dml2_prepare_mcache_programming` and then the DML2.1 implementation.
The arm64 object had a tail call into FP-capable code with no active region.
The overlay opens and closes a region at that boundary for both
architectures. The existing DML2.1 validation region at
`display/dc/dml2/dml21/dml21_wrapper.c:289` also covers the optimization
phase that invokes `dml2_top_optimization_test_function_mcache` through
its function pointer.

## Relevant changes in newer 6.12.y point releases

Reviewed the Linux stable release logs from 6.12.111 through 6.12.123. These
are candidates to evaluate against the FreeBSD port and its overlays.

| Release / stable commit | Relevance to Navi 44 |
|---|---|
| [6.12.111](https://cdn.kernel.org/pub/linux/kernel/v6.x/ChangeLog-6.12.111) `25bec2425c3d`, `68c3564df488`, `8d1ebcf2272d`, `c76dcb18fc20` | Bounds and error handling for PSP private-buffer firmware staging, prefer the ROM BAR for the default VGA device, flexible DIG link-encoder selection and a DPMS fix for partially updated pipe context. |
| [6.12.114](https://cdn.kernel.org/pub/linux/kernel/v6.x/ChangeLog-6.12.114) `fcc51c81cb47`, `ef7d731f1df6`, `c48d5a4d2863` | Guard the optional clock bounding-box callback in `dcn401_init_hw`, check DML2.1 phantom-plane allocation, and complete pending MES ring fences on reset. Prioritize the first two for display bring-up. |
| [6.12.118](https://cdn.kernel.org/pub/linux/kernel/v6.x/ChangeLog-6.12.118) `135691aaf7a2`, `a17fa9bb8ae5`, `117e6ac89e73`, `2f51c5874db3` | Skip a stream without an OTG master in the DCN401 DTB update, preserve SMU 14.0.2 custom OverDrive settings on table upload, keep GFXOFF clear during a GFX12 SPM VMID update, and report MES ring wait timeouts. |
| [6.12.119](https://cdn.kernel.org/pub/linux/kernel/v6.x/ChangeLog-6.12.119) `f70a0ff65be0`, `29a8665880b1` | Re-enable GFXOFF for GFX12 compute and cancel idle work after video/JPEG init failures. The latter is failure cleanup, so hardware decoding still needs its own test. |

## Source and licence scope

The AMD files cited above and the DCN401/DML2.1 call sites were checked for
the MIT grant or SPDX identifier before reading their bodies. The BSD
LinuxKPI module header was checked before inspecting its metadata macro.
The GPL-only `amdgpu/cyan_skillfish_reg_init.c` was identified from its
licence line and left unread. The stable candidates above use release-log
descriptions. The first-load procedure is in
[the protected boot plan](test-boot-navi44.md).

## First-light loader mask

Use `compat.linuxkpi.amdgpu_dcdebugmask=0xc10` for DCN 4.0.1. The pinned
`drm_v6.12.110_2` defines the bits in the MIT-licensed
`drivers/gpu/drm/amd/include/amd_shared.h` and reads them in the MIT-licensed
`drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm.c`.

- `DC_DISABLE_PSR` (`0x10`) gates the PSR feature switch at line 5077.
  DCN 4.0.1 normally enables PSR there. The bit keeps both PSR v1 and
  selective update out of the first modeset and scanout.
- `DC_DISABLE_REPLAY` (`0x400`) gates the separate Replay feature switch at
  line 5098. DCN 4.0.1 can take the feature-mask fallback there. The bit
  keeps Replay out of the same first-load check.
- `DC_DISABLE_IPS` (`0x800`) sets `DMUB_IPS_DISABLE_ALL` in
  `amdgpu_dm_init` at line 2028. The default helper at line 1896 enables
  IPS for DCN 4.0.1. The override keeps display idle power transitions out
  of the first attach and modeset.

The profile leaves runtime PCI power management at the driver default.

## What the first load showed

A first load of the built modules on a real RX 9060 XT (1002:7590, DCN 4.0.1)
with the first-light mask above and the verified firmware:

- amdgpu attaches (`Initialized amdgpu 3.61.0 for drmn0 on minor 0`); the
  display core initialises; Vulkan sees the card (radv, discrete GPU).
- It lists no connector and sets no mode (`Cannot find any crtc or sizes`), so
  the display path of this delta, in particular the DCN 4.0.1 connector
  discovery, is not confirmed on hardware.
- `kldunload amdgpu` resets the machine with no panic and no dump. The unload
  (teardown) path is unexplained; until it is fixed, never unload the driver on
  this card and leave a test by reboot.
- The build did not show the problem seen with LLD 21: its modules carry no
  `Linker: LLD` mark, so the build check reads the link line of the build log
  instead (see `kb_lld` in `tools/providers/kmod.build.sh`).
