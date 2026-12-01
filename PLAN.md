# Track #2297: Radeon 890M (Strix Point) on CloudBSD, initial plan

Evidence revisions (so file:line claims can be re-checked): drm-kmod is the tree at
/home/mlapointe/rx7600/drm-kmod on amp001, tag drm_v6.12.110_1 (REPRODUCE.md:34) plus the overlay patches in
/home/mlapointe/rx7600/patches (including b3-dc-fp-aarch64.diff, which adds DRM_AMD_DC_FP for aarch64); it is a
plain copy with no .git directory, so there is no commit hash; LINUXKPI_VERSION_NUMBER 61200. Firmware snapshot:
/home/mlapointe/rx7600/drm-kmod-firmware-20260519. FreeBSD side: /usr/src is not a git tree (git log is not
available); it is FreeBSD 16.0-CURRENT, REVISION 16.0 (sys/conf/newvers.sh), the running kernel is
"#2: Fri Nov 13 00:11:58 UTC 2026" on amp001. Mesa: distfile 26.3-branchpoint in /home/mlapointe/work/gpu/distfiles;
ports files under /usr/ports. These paths are host-local to amp001, not in this repository; line numbers refer to
those revisions.

Status: first investigation, by reading only. Nothing was built, loaded or run. The laptop (Framework Laptop 16,
Ryzen AI 9 HX 370, RTX 5070 Expansion Bay module) is not reachable. Items marked UNVERIFIED come from memory or
search snippets and need a check; items marked OPEN could not be determined.

Licensing note: only MIT-headed amdgpu/DC files and the MIT ports/firmware makefiles were read. No Linux core
sources, no GPL files, no nouveau. Facts that live only in Linux core (for example the s2idle core path or
pci_upstream_bridge semantics) are recorded as open questions.

Refinement pass (second reader): the tree claims below were re-checked by grep against
/home/mlapointe/rx7600/drm-kmod and the firmware snapshot, the FreeBSD side against the BSD-licensed
/usr/src/sys/compat/linuxkpi and /usr/src/sys/kern, and the public facts against GitHub, Mesa, LLVM and
Framework community pages. Lines marked **[corrected]** replace a first-pass claim; **[resolved]** closes an OPEN
or UNVERIFIED item; items still open are marked OPEN. Section 8 is re-ordered into the critical path and section
8a adds the knob tables and man pages every work package must ship.

## Headline

The drm-kmod tree used for the RX 7600 (drm_v6.12.110_1, LINUXKPI_VERSION_NUMBER 61200) already contains every
IP block Strix Point needs: GC 11.5.x, SDMA 6.1, PSP 14.0.0, SMU 14.0.0, VCN 4.0.5, VPE 6.1, DCN 3.5.0/3.5.1,
MES 11.5, NBIO 7.11, IH 6.1, ISP 4.1. Strix Point is picked up by the generic IP-discovery PCI class match, so there
is no PCI ID table entry to add. The work is therefore not "port a new Linux version" first; it is (1) make the
existing 6.12 code probe, attach and survive on an APU on amd64 (a path never run on this host, which has only the
discrete RX 7600 on arm64), (2) pick up Strix fixes made after 6.12.110, (3) the APU-only and mobile-only pieces
(ACPI, backlight, s2idle, USB4/DP alt mode), and (4) the iGPU/dGPU seam. The riskiest unknown is that nothing in
the fleet is an RDNA 3.5 APU, so APU-specific code gets its first real run on the laptop.

## 1. Hardware identity

What the HX 370 iGPU is (public data; verify on the laptop with the test kit):

| Item | Value | Source |
|---|---|---|
| PCI ID | 1002:150e rev c1 (Radeon 880M/890M) | Ubuntu bug report listing [1002:150e] (rev c1); UNVERIFIED on the laptop |
| GC | 11.5.0 (RDNA 3.5; LLVM name gfx1150) | kernel doc IP table as seen in search snippet; see Linux amdgpu docs |
| DCN | 3.5.0 | same |
| VCN | 4.0.5 | same |
| SDMA | 6.1.0 | same |
| MP0 (PSP) | 14.0.0 | same |
| MP1 (SMU) | 14.0.0 | same |
| NBIO | 7.11 (nbio_v7_11.c) | tree |
| IH | 6.1 | tree |
| VPE | 6.1.0 | tree (vpe_6_1_0.bin) |
| MES | 11.5 | tree |
| ISP | 4.1.1 (camera ISP, optional) | tree; Phoronix "AMDGPU ISP 4.x Linux 6.11" |

Exact IP versions must be read from the live device (IP discovery table in the BIOS-provided binary or
amdgpu's own dmesg lines) before relying on the table above. Strix Halo is GC 11.5.1, Krackan GC 11.5.2.

Presence in the drm-kmod tree (paths under /home/mlapointe/rx7600/drm-kmod/drivers/gpu/drm/amd):

| IP | Status | Evidence (file:line) |
|---|---|---|
| PCI binding | present, class-match, no ID list change | amdgpu/amdgpu_drv.c:2186-2200 (CHIP_IP_DISCOVERY for VGA, DISPLAY_OTHER, ACCELERATOR classes) |
| Common/SOC | present | amdgpu/amdgpu_discovery.c:1850-1852 (GC 11.5.0/1/2 add soc21_common_ip_block) |
| GC / GFX | present | gfx_v11_0.c:1103, 1584, 2889, 5424-5494 branches for 11.5.0; MODULE_FIRMWARE gc_11_5_0_{pfp,me,mec,rlc} at gfx_v11_0.c:111-114 |
| MES | present | mes_v11_0.c:51-52 (gc_11_5_0_mes_2, gc_11_5_0_mes1) |
| SDMA | present | sdma_v6_0.c:51 (sdma_6_1_0.bin); discovery.c:2255 |
| PSP | present, shares psp_v13_0 for APU | amdgpu_psp.c:224-229 (14.0.0 -> psp_v13_0 funcs, boot_time_tmr false); psp_v13_0.c:58-59 (psp_14_0_0_toc/ta). psp_v14_0.c is for dGPU 14.0.2/3 only (psp_v14_0.c:66-77) |
| SMU | present | pm/swsmu/amdgpu_smu.c:733-735 (14.0.0/1/4 -> smu_v14_0_0_ppt); smu14/smu_v14_0_0_ppt.c in Makefile line 1233. No smu_14_0_0 firmware file exists or is expected (APU: SMU image comes with PSP); only 14.0.2/14.0.3 declare smu_*.bin (smu_v14_0.c:63-64) |
| VCN | present | vcn_v4_0_5.c; discovery.c:2347, 2425 |
| VPE | present | vpe_v6_1.c:35 (vpe_6_1_0.bin); amdgpu_vpe.c |
| DCN 3.5 | present for 3.5.0 and 3.5.1 | amdgpu_dm/amdgpu_dm.c:1283, 1902, 2381, 2503, 5063; resource/dcn35 and dcn351; Makefile dml/dcn35, dml/dcn351, dml2, clk_mgr/dcn35 etc. |
| DMUB firmware | present | amdgpu_dm.c:150 (dcn_3_5_dmcub.bin), :153 (dcn_3_5_1) |
| IH/NBIO/MMHUB/HDP/UMSCH | present | Makefile lines 449-571 (ih_v6_1, nbio_v7_11, mmhub_v3_3, hdp_v6_0, umsch_mm_v4_0, isp_v4_1_x) |
| ACPI (ATIF/ATCS/VFCT) | built on amd64 and on aarch64; only an amd64 laptop has the ATIF/ATCS objects to run it against **[corrected]** | kconfig.mk:64-68 (ACPI, ACPI_SLEEP on amd64/i386), :55-58 (ACPI on aarch64); amd/amdgpu/Makefile:1169-1170 builds amdgpu_acpi.c when KCONFIG has ACPI*; amdgpu_acpi.c:42-50 has a FreeBSD block; the existing arm64 object tree (rx7600/drmobj-arm64gpu) already holds amdgpu_acpi.o |
| s0ix helpers | present; the sleep-state variable is provided by FreeBSD linuxkpi **[resolved]** | amdgpu_acpi.c:1403, 1504, 1517 read pm_suspend_target_state (the s0ix function is defined at :1514, its test at :1517); /usr/src/sys/compat/linuxkpi/common/src/linux_acpi.c:62,132,136,150 defines it and sets PM_SUSPEND_TO_IDLE on POWER_STYPE_SUSPEND_TO_IDLE, PM_SUSPEND_MEM on POWER_STYPE_FW_SUSPEND, PM_SUSPEND_ON at resume |
| DCN 3.6 / GC 11.5.3 | lacking (not Strix Point) | no dcn36 directory in display/dc/resource; firmware dcn_3_6_dmcub.bin and gc_11_5_3 exist in the firmware tree for a later part |
| Newer RDNA 3.5 / 4m parts | lacking, not needed for 890M | public Phoronix notes on GFX 11.5.6 and GFX12.1 |

Partly present or risky inside "present":
- DC_FP: DCN 3.5 display mode library code is floating point. kconfig.mk sets DRM_AMD_DC_FP on amd64 (:80) and, by
  our overlay patch b3-dc-fp-aarch64.diff, on aarch64 (:59-61; upstream drm-kmod does not set it there). Both
  architectures build the dcn35/dcn351/dml2 objects (the arm64 object tree holds dcn35_*.o), so the amd64 path needs
  kernel FPU save/restore in the DC_FP_START wrapper and every fix in A2 changes arm64-built code too. On arm64 the RX 7600 work found an
  unguarded dml_init_instance (see /home/mlapointe/rx7600/RESULT.md step 3); the same class of bug may exist in the
  dcn35/dcn351/dml2 code but amd64 behaviour is unproven here. **[resolved: yes]** The same bug is present:
  display/dc/resource/dcn35/dcn35_resource.c:1972 and dcn351/dcn351_resource.c:1950 call dml_init_instance()
  (FP code) with no DC_FP_START/END around it, exactly the dcn321 case fixed by
  /home/mlapointe/rx7600/patches/patch-dcn321-dml-init-fp.diff. The other dcn35 FP entry points are guarded:
  dcn35_resource.c:1749-1751 (dcn35_decide_zstate_support), dml2/dml2_wrapper.c:739-747 and 789-797
  (dml2_init), dml/dcn35/dcn35_fpu.c:501-503; the resource funcs point at *_fpu functions that callers wrap.
  dcn35_clk_mgr.c and dcn35_smu.c contain no float/double. A full static scan (every double/float user in
  dcn35, dcn351, dml2, dml21 and its callers) is still a work package; on FreeBSD kernel_fpu_begin() is the
  linuxkpi one on both arches (display/amdgpu_dm/dc_fpu.c:94-96), so the fix is the same patch for amd64 and arm64.
- Module parameters on FreeBSD are sysctls and loader tunables under compat.linuxkpi.<prefix><name>, where <name> is
  the first argument of module_param_named (moduleparam.h:38 and :59-60) and amd/amdgpu/Makefile:1351 compiles amdgpu
  with LINUXKPI_PARAM_PREFIX=amdgpu_. **[verified]** Names read from amdgpu_drv.c (MIT header checked first):
  dcdebugmask (:915), dcfeaturemask (:908), ppfeaturemask (:525), dpm (:394), aspm (:411), runpm (:421),
  gttsize (:315), gartsize (:307), and our patch's verbose_attach (patch-drivers_gpu_drm_amd_amdgpu_amdgpu__drv.c).
  The sysctls are therefore compat.linuxkpi.amdgpu_dcdebugmask, amdgpu_dcfeaturemask, amdgpu_ppfeaturemask,
  amdgpu_dpm, amdgpu_aspm, amdgpu_runpm, amdgpu_gttsize, amdgpu_verbose_attach. The first-pass names
  amdgpu_dc_debug_mask, amdgpu_runtime_pm and amdgpu_gtt_size were C variable names and do not exist as tunables.
  Table in 8a.
- Patches on top of upstream in our tree (overlay): verbose attach logging, psp_wait_for diagnostics, and a bounded
  pci_upstream_bridge walk (patches/patch-drivers_gpu_drm_amd_amdgpu_*). The bridge walk matters on the laptop
  because the iGPU sits behind a root port and the dGPU behind a hot-pluggable Expansion Bay path.

## 2. drm-kmod and LinuxKPI gap

Tracked version: the tree is Linux DRM 6.12.110 (drm_v6.12.110_1; linuxkpi_version.mk LINUXKPI_VERSION_NUMBER=61200).
The ports tree has drm-612-kmod at 6.12.110 and drm-latest-kmod at 6.12.85 (graphics/drm-*/Makefile.version).
drm-612-kmod is ONLY_FOR_ARCHS=amd64 in the stock ports; our overlay adds aarch64.

Which Linux version added full Strix support: public reporting shows the IP plumbing in the 6.10 to 6.11 window
(ISP 4.x in 6.11) and Strix firmware pushed in 2024; Phoronix's 890M review needed a current kernel, Mesa and
linux-firmware. Later cycles kept adding Strix fixes. Since the tree is 6.12, all initial enablement is in. UNVERIFIED
exact first-working kernel; to settle it read the amdgpu release history (public) and diff the MIT amdgpu/DC sources of
6.12.110 against the newest 6.12.y and 6.18+ trees.

Recommended approach:
1. Stay on 6.12.x as the base (amd64 stock ports path, matches the RX 7600 arm64 work and the linuxkpi we already
   carry). First make 6.12.110 probe on real Strix hardware.
2. Build a "Strix delta list": every commit touching amdgpu/DC/PM for GC 11.5.0, DCN 3.5, SMU 14.0.0, VCN 4.0.5,
   VPE, and APU suspend/resume between 6.12.110 and the current upstream amdgpu. Backport selected ones as overlay
   patches (same mechanism as the four existing patch-drivers_* files). **[resolved]** Upstream freebsd/drm-kmod
   state (https://github.com/freebsd/drm-kmod/branches/all, /tags, api branches list): branches are master,
   6.12-lts, 6.6-lts, 6.1-lts, 5.15-lts, 5.10-lts and older; there is no 6.13+ branch. Tags drm_v6.13 and
   drm_v6.14 exist (both from master, "DRM drivers from Linux 6.13/6.14"), and master's recent commits say
   "Reduce diff with Linux 6.14 [FreeBSD]" plus amdgpu work ("Reserve VRAM through the end of the EFI
   framebuffer"). The newest 6.12 tag is drm_v6.12.110_2 (head of 6.12-lts); our overlay and the stock ports pin
   drm_v6.12.110_1, so the first base step is the bump to _2 and a read of what changed. LinuxKPI version for
   6.14 is not stated on those pages; read linuxkpi_version.mk at the drm_v6.14 tag before any base move.
3. Only if the delta list is large, plan a version bump of the whole tree, which means bumping LINUXKPI_VERSION and
   re-testing RX 7600, i915 and the arm64 patches.
4. A reported regression exists on a 6.17 Ubuntu kernel where amdgpu fails to probe the 890M with -22 (EINVAL) on one
   build and works on the previous one (launchpad bug found via search; no fix seen). Record this as a reason not to
   chase "latest" blindly.

LinuxKPI functions needed that FreeBSD may lack **[corrected: mostly resolved by reading
/usr/src/sys/compat/linuxkpi (BSD-2-Clause)]**. Every symbol the APU-only paths call was looked up in
/usr/src/sys/compat/linuxkpi/common/{include,src}; all of the first-pass suspects are present:

| Symbol (caller) | linuxkpi | Note |
|---|---|---|
| pm_suspend_target_state (amdgpu_acpi.c:1403,1504,1517; amdgpu_acpi_is_s0ix_active is defined at :1514) | present, linux_acpi.c:62-150 | set from the kernel power_suspend event: POWER_STYPE_SUSPEND_TO_IDLE -> PM_SUSPEND_TO_IDLE, FW_SUSPEND -> PM_SUSPEND_MEM |
| acpi_target_system_state | present, linux_acpi.c:205/377 | same event source |
| acpi_video_backlight_use_native / acpi_video_register_backlight (amdgpu_dm.c:4853-4856) | present, include/acpi/video.h:73-81 | stubs: always "use native", register is a no-op; amdgpu always creates its own backlight |
| backlight_device_register | present, include/linux/backlight.h:73-76, src/linux_pci.c:2482-2517 | wraps FreeBSD backlight(9); userland backlight(8) works unchanged |
| ACPI_HANDLE, acpi_get_handle, acpi_evaluate_object, acpi_get_name (amdgpu_acpi.c:1327-1371, amdgpu_bios.c:304-309) | present, include/linux/acpi.h:40-43, acpi_bus.h, linux_acpi.c:69-72 | ATIF/ATCS/ATRM lookups compile and resolve the handle from the PCI device |
| acpi_get_table (amdgpu_bios.c:401, VFCT) | present | VBIOS from VFCT on the APU is supported |
| acpi_dev_get_first_match_dev, acpi_dev_present (amdgpu_acpi.c:1113) | present, acpi_bus.h:43-45 | XCC/NUMA path, dGPU server only |
| register_acpi_notifier (amdgpu_acpi.c:1283) | present, acpi_bus.h:53 | only the AC-adapter event is wired (linux_acpi.c "acad"); ATIF display-switch and brightness-key notifies on the GPU ACPI node are NOT delivered. OPEN: needed for brightness hotkeys on the laptop? Record in the kit |
| dmi_check_system, dmi_get_system_info, dmi_match (amdgpu_dm.c:1746, retrieve_dmi_info) | present | panel quirk table can take a Framework entry if needed |
| pci_find_ext_capability (amdgpu_device.c:1579), pci_get_class | present | |
| kernel_fpu_begin (dc_fpu.c:96) | present, linux_fpu.c | same wrapper on amd64 and arm64 |
| xarray (numa_info_xa) | present, linux_xarray.c | |
| request_firmware | present, linux_firmware.c:59-130 | see section 3 for the lookup order |

Not called by amdgpu at all (first-pass suspects struck): acpi_get_first_physical_node, acpi_video_get_backlight_type,
acpi_lid_open, cpu_feature_enabled, pm_suspend_via_firmware (declared in linuxkpi but unused here). So the expected
gap is not missing symbols but semantics: (a) ACPI notify delivery for ATIF, (b) a FreeBSD build has never linked
the Strix IP objects on amd64 here, so the nm -u check (build-only, fleet amd64 host) stays as the proof, (c) TTM
GTT behaviour with a large UMA/GTT split (section 5). Standing rule: AMD stays on drm-kmod/LinuxKPI; any LinuxKPI
addition is for AMD/Intel only, nothing new for NVIDIA.

## 3. Firmware

The firmware is loaded by name through request_firmware. Files per IP block for Strix Point (names exist in
/home/mlapointe/rx7600/drm-kmod-firmware-20260519/amdgpukmsfw-files and the ports flavours of
graphics/gpu-firmware-amd-kmod):

| Block | Files | Where requested |
|---|---|---|
| PSP | psp_14_0_0_toc.bin, psp_14_0_0_ta.bin | psp_v13_0.c:58-59 (no sos for APU: the SoS runs from the on-chip/SPI image) |
| SMU | none (14.0.0) | APU: no separate smu file |
| GC | gc_11_5_0_pfp, _me, _mec, _rlc, _imu, _mes_2, _mes1 (.bin) | gfx_v11_0.c:111-114; mes_v11_0.c:51-52; IMU in gfx_v11_0.c IMU loader |
| SDMA | sdma_6_1_0.bin | sdma_v6_0.c:51 |
| VCN | vcn_4_0_5.bin | vcn_v4_0_5.c |
| VPE | vpe_6_1_0.bin | vpe_v6_1.c:35 |
| DMUB | dcn_3_5_dmcub.bin | amdgpu_dm.c:150 |
| ISP | isp_4_1_1.bin (camera, optional) | amdgpu_isp.c |
| UMSCH | umsch_mm_4_0_0.bin (optional) | umsch_mm_v4_0.c |

All of these are present in the 20260519 firmware snapshot (re-checked with find: all 15 files under
amdgpukmsfw-files/, smu_14_0_0 absent as expected; the snapshot also carries gc_11_5_3_* and dcn_3_6_dmcub for a
later APU, not needed). IMU firmware is requested by imu_v11_0.c:40 (gc_11_5_0_imu.bin) **[corrected: not by
gfx_v11_0.c]**. The ports flavour gc_11_5_0 etc. exists
in graphics/gpu-firmware-amd-kmod/Makefile (flavours list includes gc_11_5_0, psp_14_0_0, sdma_6_1_0, vcn_4_0_5,
vpe_6_1_0, dcn_3_5, isp_4_1_1, umsch_mm_4_0_0). Comparison with the RX 7600 set built in REPRODUCE.md:
gc_11_0_2, psp_13_0_7, smu_13_0_7, sdma_6_0_2, vcn_4_0_4, dcn_3_2_1. Strix adds vpe_6_1_0, isp, umsch_mm and drops
smu_*; psp changes from sos+ta to toc+ta; gc adds a mes_2 file alongside mes1.

Delivery rule (Mark): we never commit or package the firmware blobs. Existing FreeBSD practice is to ship them as
kmods built from a committed copy of linux-firmware; that does not satisfy our rule. Plan: a small fetch tool
(devd-driven, auto, no manual step) gpufw that on attach of 1002:150e downloads the manifest's files from the
linux-firmware repository over HTTPS, verifies each sha256 against the manifest committed in our repo, and installs
to the firmware path the driver reads. The manifest records names, hashes and the source revision, not blobs.
Design rules **[corrected after review]**:
- There is no runtime "latest" channel. The manifest is the only authority. "Latest" is a manifest-regeneration
  command (gpufw manifest update) that fetches the newest tree and writes a new manifest; its output is a reviewed
  change to the repo, never applied on a user's machine. A hostile or compromised source can therefore not supply
  both blob and hash.
- The manifest is generated from the MODULE_FIRMWARE strings in the built driver objects (not hand-written). The A3
  dry run resolves the file set from the PCI ID and fails unless it equals the set extracted from the objects.
- A file name is accepted only if it matches ^[a-z0-9_]+\.bin$ and is in the manifest's fixed set. Each file is
  written to a temporary name created with O_EXCL|O_NOFOLLOW, hash-verified, then rename()d into place. A target_dir
  that is a symlink is refused.
- The driver itself reads /boot/firmware/amdgpu/*.bin with no check (subr_firmware.c:270-299), so an rc hook re-hashes
  every manifest file against the manifest before amdgpu loads and refuses to load amdgpu if any file is missing,
  truncated or different.
- The live image gets the files pre-fetched at build time on the builder (fetched, hash-verified, never committed).
  On an installed system's first boot, amdgpu is not loaded from kld_list: an rc script that REQUIREs NETWORKING runs
  the fetch and then kldloads amdgpu, so the driver never attaches without firmware. If the fetch fails, the message
  on the console and in --json names the missing file, the target directory and the command to run
  (gpufw fetch --device 1002:150e).
**[resolved]** Lookup order on FreeBSD (BSD sources): linuxkpi request_firmware
(/usr/src/sys/compat/linuxkpi/common/src/linux_firmware.c:59-130) calls firmware_get_flags() with the name as
requested ("amdgpu/gc_11_5_0_pfp.bin"), then the basename, then the '/', '.', '-' flattened forms. firmware(9)
(/usr/src/sys/kern/subr_firmware.c:340-372) first tries to kldload a module named after the image, and when that
fails reads the plain file /boot/firmware/<imagename> (fw_path at :267, try_binary_file at :270-299; the single
path element is a documented TODO). Registered names that look like absolute paths also match requests for the
trailing components (:160-176). So the fetch tool writes exactly /boot/firmware/amdgpu/<file>.bin, no kmods, no
name mangling; the amdgpukmsfw .ko route used for the RX 7600 (REPRODUCE.md:42-45) is replaced, and the RX 7600 is
the first regression test of the file route.

Version coupling: linux-firmware must be new enough for the kernel's expected file versions; Strix firmware had
revisions in 2024 and after (public Phoronix items "AMD Updates DMCUB Firmware For RDNA3.5 Graphics With Strix Point").
The 20260519 snapshot is recent. Record the sha256 of each file the laptop test kit actually loads.

## 4. Userspace

Mesa in ports: graphics/mesa-dri, mesa-libs MESAVERSION 26.2.2; graphics/mesa-devel tracks 26.3-branchpoint;
libdrm 2.4.134. Mesa source seen (distfile 26.3-branchpoint in /home/mlapointe/work/gpu/distfiles): Strix Point is CHIP_STRIX1
("Ryzen AI 360-375") in src/amd/common/amd_family.h:130; Strix Halo is CHIP_STRIX_HALO. So the identifier Mesa
uses is STRIX1, GFX level 11.5.

Minimums **[corrected, from release notes]**: LLVM lists gfx1150 and gfx1151 (APU, RDNA 3 table) from LLVM 17.0.1
(https://releases.llvm.org/17.0.1/docs/AMDGPUUsage.html; 16.x not checked). Mesa's first gfx11.5 code is in 24.0.0
("ac: add missing gfx11.5 bits", "radeonsi: emit SQ_NON_EVENT for GFX11_5", https://docs.mesa3d.org/relnotes/24.0.0.html),
with the ACO gfx11.5 instruction-selection series in 24.2.0 (https://docs.mesa3d.org/relnotes/24.2.0.html). Practical
floor: Mesa 24.2 + LLVM 17. We ship Mesa 26.2.2 and LLVM 19 default (Mk/bsd.default-versions.mk:117 LLVM_DEFAULT 19;
llvm20-23 present), far above it. RADV uses ACO and needs no LLVM at runtime; radeonsi uses LLVM by default for shaders
(ACO option exists) and for the compute path. Ports options re-checked: mesa-dri Makefile:35 OPTIONS_GROUP_GALLIUM
includes radeonsi, :65 OPTIONS_GROUP_VULKAN includes radv, both default on (:60-61, :79-80); libdrm 2.4.134; libva and
libva-utils ports exist. Video: graphics/mesa-dri/Makefile.common:82 passes -Dvideo-codecs=all (read; it enables the full codec set
  for gallium VA-API and Vulkan Video). Libva ports exist (multimedia/libva, libva-utils present; no libva-mesa-driver
  port was seen, Mesa provides the VAAPI driver from mesa-dri). The check that the built mesa-dri package exposes the
  VAAPI/video-codecs options is a done-when item of A4. Decode of H.264/H.265/AV1 on VCN 4.0.5 comes from radeonsi's
VAAPI; encode likewise. VPE is used only for scaling/conversion paths; no mainstream userspace uses it yet.

Window system: Wayland compositors (Wayfire already runs on the RX 7600 with radeonsi, per RESULT.md). On amd64 the
same stack is untested on AMD hardware here.

## 5. APU specifics

- Memory: an APU has a BIOS-set carve-out (UMA) plus GTT in system RAM. amdgpu sizes VRAM from the carve-out and GTT
  from system RAM (gtt_size). The 890M has no PCIe-attached local VRAM, so the erratum-driven Device-mapped BAR
  work done for the Altra does not apply on amd64. The Framework BIOS exposes a UMA frame buffer size setting
  (UNVERIFIED). Plan: record vram_total, gtt_total, visible_vram in the test kit JSONL and test with a large and a
  small carve-out. OPEN: how TTM maps GTT pages on FreeBSD and the cost of large GTT under linuxkpi (page allocator,
  contiguous allocations, DMA32 fallback).
- ACPI: amdgpu_acpi.c is built on amd64 and aarch64 (kconfig.mk:55-58, 64-68). ATIF (display notifications, backlight brightness events) and ATCS (PCIe
  performance, power) objects are on the iGPU device node. VFCT (VBIOS image in ACPI) is the VBIOS source on APUs;
  amdgpu_bios.c reads it. The Radeon expansion-card VBIOS is not applicable. Needs: ACPI namespace lookup for the PCI
  device via the FreeBSD acpi_get_handle path used by the amdgpu_acpi.c FreeBSD block (line 42). Can be tested
  on a fleet host as a compile check only; the objects are in the laptop's tables. Dump the laptop DSDT/SSDT/VFCT with
  the test kit (acpidump) to read ATIF/ATCS presence, without reading any GPL code.
- Backlight **[resolved]**: amdgpu_dm.c:4853-4877 registers a native backlight device; linuxkpi answers
  acpi_video_backlight_use_native() = true unconditionally (include/acpi/video.h:77-81) and
  backlight_device_register maps onto backlight(9) (linux_pci.c:2482-2517), so brightness is set with backlight(8)
  and no new provider is needed. FreeBSD's own acpi_video(4) also exists; whether it claims the panel on this DSDT
  and fights amdgpu is a laptop-only check (kit: list /dev/backlight/*, step up/down through each). Brightness
  hotkeys arrive as ACPI notifies on the GPU node (ATIF) or as keyboard events; the ATIF notify is not delivered by
  linuxkpi (section 2 table). The panel is eDP with AUX/PWM or DPCD backlight; DPCD backlight is likely (UNVERIFIED).
- IPS (Idle Power States, DCN 3.5 only) **[new]**: amdgpu_dm.c:1896-1910 defaults DCN 3.5.x to
  DMUB_IPS_RCG_IN_ACTIVE_IPS2_IN_OFF; IPS2 is the usual freeze/black-screen source on RDNA 3.5 APUs with new DMUB
  firmware. First light runs with IPS disabled (compat.linuxkpi.amdgpu_dcdebugmask bit DC_DISABLE_IPS 0x800, include/amd_shared.h:316-322),
  then re-enabled as its own test step.
- eDP / panel features: 2560x1600 165 Hz VRR panel. PSR (panel self refresh) and Panel Replay exist in DC for DCN 3.5
  (amdgpu_dm PSR paths). Recommended default: PSR off at first light, enable after verification, because PSR bugs
  are a common source of freezes on RDNA 3.5 APUs (public reports; UNVERIFIED for this panel). The module
  parameters are verified in section 1 (amdgpu_dcdebugmask, amdgpu_ppfeaturemask); the kit sets them through loader.conf
  and reads each back after load (8a).
- USB4 and DP alt mode: the Framework 16 USB-C ports drive DP alt mode through the AMD USB4 router and the PD
  controller. Display over USB-C (DCN DIO link encoders, USB4 DPIA in DC: dcn35 dpia code in dc/link) requires
  a working USB4 host router driver and a PD driver on FreeBSD. **[resolved, partly]** FreeBSD CURRENT has
  thunderbolt(4) (/usr/src/sys/dev/thunderbolt, BSD-2-Clause, amd64 only per conf/files.amd64:390-393) with a
  generic USB4 NHI class match (nhi_pci.c:101-102, PCIP_SERIALBUS_USB_USB4), so the AMD USB4 host router would
  attach; it is commented out of GENERIC because it "breaks suspend/resume in some instances"
  (amd64/conf/GENERIC:346-348). There is no Type-C port manager or PD/UCSI driver in the tree (no dev/typec,
  dev/ucsi). Docks and alt-mode displays are therefore out of scope for first light; the internal panel first,
  then the dGPU module's own rear ports belong to the NVIDIA work. A later package can test DP alt mode on the
  side ports, which the PD controller may negotiate on its own without host software (laptop-only check).
- s2idle: the Framework 16 with the HX 370 uses modern standby (S0ix style). amdgpu_acpi_is_s0ix_active
  (defined at amdgpu_acpi.c:1514, testing pm_suspend_target_state at :1517) tests the Linux sleep target; on FreeBSD an
  equivalent must tell amdgpu "this suspend is s2idle" so it runs the _s0ix_ suspend flow (SMU notifications, DISPLAY
  OFF via DMUB). Sleep-program children (s2idle platform support and the suspend/resume test harness) own the
  platform side; this work provides the amdgpu PM callbacks (amdgpu_device_suspend/resume, amdgpu_pmops_*).
  **[expected, not yet shown]** FreeBSD CURRENT already has suspend-to-idle as a sleep type (sys/power.h:81
  POWER_STYPE_SUSPEND_TO_IDLE; kern/subr_power.c:171-180 sysctls kern.power.supported_stype, kern.power.suspend,
  kern.power.standby, kern.power.hibernate; dev/acpica/acpi.c:658 "suspend-to-idle is always supported on x86"), and
  linuxkpi's power_suspend event handler (linux_acpi.c:120-150) maps it to pm_suspend_target_state =
  PM_SUSPEND_TO_IDLE. We expect that to make amdgpu_acpi_is_s0ix_active true, but it is not shown that the event
  handler runs before amdgpu's suspend method on the bus walk, so amdgpu could read a stale PM_SUSPEND_ON. C3 proves
  or refutes it with a kit step that logs pm_suspend_target_state and the s0ix flag at amdgpu suspend entry, first run
  on the RX 7600 (kern.power.suspend set to the s2idle name; the RX 7600 is a dGPU, so the flag is expected false
  there, which shows the logging works and the order of events). The open part beyond that is whether the platform
  path (LPS0 _DSM calls, EC, wake sources) exists and works on this firmware, which the sleep program owns. The kit
  sets kern.power.suspend to the s2idle name reported by kern.power.supported_stype and records residency.
  Test without the laptop: suspend/resume on the RX 7600 (S3-style dGPU suspend) proves the generic amdgpu_pm path,
  not s2idle APU specifics.

### The iGPU/dGPU seam (NVIDIA side out of scope)

- **[corrected, community-sourced]** The Framework 16 BIOS has an "NVIDIA Mux" setting (F2, Advanced) with two
  values: "Hybrid" (default: the panel is on the iGPU, the dGPU only offloads rendering) and "NVIDIA GPU-Only
  (Discrete Mode)", in which the dGPU drives the built-in panel directly and the AMD iGPU is fully disabled
  (https://community.frame.work/t/how-do-i-disable-onboard-graphics/86406, user answer, not Framework
  documentation; Framework's product page and blog returned 408 on fetch). So there is a hardware mux, but no
  third "Advanced Optimus" mode was found, and in Discrete mode the 890M does not exist for the OS. This plan
  targets Hybrid; Discrete mode is purely the NVIDIA work's case. Users report the module's two rear USB-C ports
  are dGPU display outputs and the side expansion-card ports are iGPU
  (https://community.frame.work/t/fw16-rtx-5070-rear-usb-c-stopped-detecting-displays-across-reboots-only-a-full-power-off-fixed-it/85601);
  the module has its own PD controller (same thread). UNVERIFIED against Framework docs; the kit records which
  DRM device owns eDP-1 and each USB-C connector, in both BIOS modes.
- Render offload: NVIDIA renders into a buffer shared by dma-buf and the AMD iGPU scans it out (PRIME-style). amdgpu
  supports dma-buf import/export through drm_prime; linuxkpi's dma-buf support is in tree (drm-kmod has a dmabuf
  directory). The native NVIDIA driver has no LinuxKPI by rule, so interoperation must be through a neutral buffer
  sharing mechanism both drivers speak. OPEN: what the native NVIDIA stack exposes for buffer export (a dma-buf
  equivalent, a DRM prime-like fd, or Vulkan external memory); decide in the open questions.
- Both GPUs must suspend and resume: order of device suspend/resume on the same PCI root, the dGPU in the expansion
  bay should not block the iGPU resume. Keep the iGPU independent of the dGPU being present or absent.
- The expansion bay also has display outputs for the dGPU module (module has DP/HDMI on the card). Which GPU a connector
  hangs off is a per-device fact for the display stack, so the compositor must handle two KMS devices.

## 6. arm64

The HX 370 is amd64 only. For arm64 this means: the same amdgpu driver and firmware on arm64 hosts with discrete cards
of the same RDNA generation. The RX 7600 (Navi 33, gc_11_0_2, DCN 3.2.1) on amp001 (Ampere Altra) already runs
console and a Wayfire desktop (RESULT.md), using the arm64 patches in /home/mlapointe/rx7600/patches
(linuxkpi io, align fixup, DC_FP on aarch64). Phoenix/Hawk Point/Strix are APUs with no arm64 host. Consequences:
- Everything Strix-specific (GC 11.5, DCN 3.5, SMU 14.0.0 APU path, ACPI ATIF on the iGPU node) cannot run against
  hardware on arm64 that we have, even though the objects are compiled there.
- The arm64 build must still compile with the same driver source, so Strix files must stay buildable on arm64
  (build-only check for the new overlay patches). Keep new APU code behind generic IP-version checks so it does not
  break arm64.
- Dedicated RDNA 3.5 cards do not exist. The closest dGPU generations are RDNA 3 (RX 7600 here). The DCN 3.5 display code is not
  exercised by any fleet card; DCN 3.2.1 is the nearest (shared hwss, dio, dccg, dml2 core).
Not every WP is behaviour-neutral on arm64: A1 (base pin _2) and A2 (DC_FP guards in dcn35_resource.c and
dcn351_resource.c) change code that arm64 also compiles and links (amdgpu_acpi.c and the dcn35/dcn351 objects are
in the arm64 build; DC_FP is on there through our overlay patch). The RX 7600 attach-and-modeset run on amp001 is
therefore a done-when item of both A1 and A2, and each WP carries an arm64 build check.

## 7. Fleet-first test path

Fleet GPUs sharing IP with Strix Point:
- RX 7600 on amp001 (arm64): GC 11.0.2, SDMA 6.0.2, VCN 4.0.4, DCN 3.2.1, PSP 13.0.7, SMU 13.0.7, MES 11.0.2, IH 6.0,
  NBIO 7.x. Shared code: soc21, gfx_v11_0 (same file, different IP-version branches), mes_v11_0, sdma_v6_0, vcn_v4_0
  family, DC core, amdgpu_dm, DML2, memory manager, PM framework. It can prove: GFX11/MES/SDMA ring bring-up, command
  submission with RADV and radeonsi, DC atomic modeset, dma-buf import/export, video decode on VCN 4.x, the generic
  amdgpu suspend/resume path, the firmware fetch tool end to end (with RX 7600 firmware names), and the JSONL test
  recorder.
- Any other AMD GPU on amd64 fleet hosts (OPEN: none were enumerated in this pass). If an amd64 host with Phoenix
  or Hawk Point APU (GC 11.0.1/11.0.4, DCN 3.1.4 or 3.5) existed it would be the best APU proxy; none known.
- What cannot be proven off-laptop: APU memory (UMA carve-out), PSP 14.0.0 TOC load, SMU 14.0.0 APU interface, DCN 3.5
  display paths, ATIF, eDP PSR/Panel Replay, USB4/DPIA, s2idle on this firmware, the NVIDIA seam.
- Fleet-only checks that are worthwhile: build amdgpu for amd64 with the Strix IP blocks and no module load; verify no
  undefined symbols; run with amdgpu on an amd64 box that has any supported AMD card, if one exists (amd64 DC_FP FPU
  handling is the first thing to prove). Static scan of dcn35/dcn351/dml2 call sites for FP outside DC_FP_START
  (as done for dcn32). QEMU does not model amdgpu hardware; no virtual proof.

Live-image test kit (a stripped-down CloudBSD live image from the normal release flow, run by Mark):
contents: the drm-kmod amd64 build, the firmware fetch tool and manifest, mesa-dri/mesa-libs/vulkan-tools/libva-utils/mesa-demos,
drm_info, acpidump/devinfo, a one-shot boot entry, a self-recording runner. It records JSONL, one object per test,
fields: version (schema number plus integer parts), host identity (DMI product, BIOS version, kernel, drm-kmod
version numbers as integers), step id, command, exit code, duration ms, evidence paths, pass/fail/skip, and artifacts
(dmesg tail, loaded firmware names with sha256, IP versions from dmesg, connector list per DRM device, vram/gtt
sizes). Tests: (1) probe: dmesg IP versions and firmware loads, (2) KMS: connectors, modes, 2560x1600@165 selected,
(3) vulkaninfo (RADV, device name, version) and a vkcube/headless compute run, (4) glxinfo/eglinfo radeonsi on Wayland,
(5) VAAPI decode and encode via vainfo and a short ffmpeg run, (6) backlight up/down, (7) suspend/resume cycles with
and without NVIDIA present, (8) S0ix residency counters if exposed, (9) hot-plug of a USB-C display, (10) dGPU render
with iGPU scanout via buffer sharing, (11) PSR on/off compare, (12) tunable read-back: after load, every tunable the profile set is read back with sysctl
compat.linuxkpi.<name> and the step fails if it is absent or its value differs from the profile, and the kit validates
the profile against the accepted-value table before writing loader.conf. Results are reported with the one-shot boot environment (BE) approach
(self-recording, return to the normal BE); the kit must mark each test as unreachable-without-laptop where fleet hosts
cannot run it.

## 8. Work packages (proposed children of #2297), critical-path order

Ordering rule: everything provable on fleet hosts comes first and must be green before the live image is cut;
the first laptop milestone is a KMS console on the eDP panel; Vulkan/GL, video, s2idle and the NVIDIA seam follow
and each only needs the previous laptop result. Every WP: amd64 and arm64 build check (the Strix files must stay
buildable on arm64 even though nothing arm64 runs them), negative unit tests for every error path, man page
(mandoc -T lint) for every user-visible interface, --json/--jsonl with a versioned schema for every tool, versions
as string plus integer parts, no vendor lists in shared tooling (provider registry). Phases: A fleet-only,
B first laptop boot, C laptop follow-ups.

### A1. Base bump and amd64 build-only of the Strix IP blocks
Scope: move the overlay pin from drm_v6.12.110_1 to drm_v6.12.110_2 (read the delta first; it is the head of
upstream 6.12-lts), build drm-kmod for amd64 on a fleet amd64 builder with the Strix objects (gfx_v11_0 11.5.0
branches, psp 14.0.0 via psp_v13_0, smu_v14_0_0_ppt, vcn_v4_0_5, vpe_v6_1, dcn35/dcn351/dml2, amdgpu_acpi.c), do
not load it; run nm -u against the target kernel and diff with the arm64 RX 7600 build's list; build arm64 too.
Depends on: none. Done when: both builds link with zero unresolved symbols outside the kernel/linuxkpi export set,
the symbol diff is recorded, the overlay patches still apply to _2, the arm64 build's object list contains
amdgpu_acpi.o and the dcn35/dcn351 objects (checked by a grep that fails if they are absent), and the RX 7600 attaches
and modesets on amp001 with the _2 arm64 build (the base bump changes arm64 source). Test without laptop: build checks
plus the RX 7600 run. Test on laptop: none.

### A2. DC_FP audit and fix for dcn35, dcn351, dml2 and dml21
Scope: static scan of every float/double user and every caller in display/dc/{resource/dcn35,resource/dcn351,
dml/dcn35,dml/dcn351,dml2,dml2/dml21,clk_mgr/dcn35} for calls outside DC_FP_START/END; the scanner becomes a
small tool (dcfpcheck, table + --json, man page) so it reruns on every base bump; fix the two confirmed sites
(dcn35_resource.c:1972, dcn351_resource.c:1950 dml_init_instance) as overlay patches like patch-dcn321-dml-init-fp.
Depends on: A1. Done when: the scanner reports zero unguarded sites for dcn32/dcn321/dcn35/dcn351/dml2, the RX 7600
on amp001 attaches and modesets with the patched tree (the guards are compiled on arm64 too), and arm64 builds. Test without laptop: RX 7600 attach and modeset
(shares dml2 and the DC core). Test on laptop: covered by B1 (no FP panic during DC init).

### A3. Firmware fetch tool (gpufw) and manifest
Scope: a provider-based tool with an amdgpu provider. The manifest of {name, sha256, source revision} per IP-version
set is generated from the MODULE_FIRMWARE strings of the built driver objects (no blobs in any repo or package). The
set for a device is resolved from the IP versions amdgpu reports, or the PCI ID before attach. There is no runtime
"latest": a regeneration command (gpufw manifest update) produces a new manifest as a reviewed change. Fetch from the
linux-firmware tree over HTTPS, accept only names matching ^[a-z0-9_]+\.bin$ that are in the manifest, write to a
temp name with O_EXCL|O_NOFOLLOW, verify sha256, rename() into /boot/firmware/amdgpu/<name>.bin; refuse a symlinked
target_dir. devd rule on attach of vendor 0x1002 display class; an rc script (REQUIRE NETWORKING) that fetches, re-hashes
every manifest file and only then kldloads amdgpu (amdgpu is not in kld_list); a failure message naming the file,
the directory and the command to run; --json status; man pages gpufw(8), gpufw.conf(5). Knobs in 8a. Depends on:
A1, whose built driver objects carry the MODULE_FIRMWARE strings the manifest is generated from. Done when: on amp001
the amdgpukmsfw kmods are removed, gpufw places the Navi 33 set, amdgpu attaches from the
files (dmesg shows the firmware versions); the Strix set resolves and verifies on a fleet host without a device (dry
run by PCI ID 1002:150e) and the dry run fails unless the PCI-ID-derived set equals the set extracted from the driver
objects; and these negative tests pass: (1) a manifest or listing entry named ../../tmp/pwn.bin is refused and
nothing is written outside target_dir; (2) a source serving a modified blob with a recomputed manifest is refused
(the manifest comes from the repo, not the source); (3) a truncated file already on disk is detected by the rc re-hash
and amdgpu is not loaded; (4) a corrupted download is refused with a clear error; (5) an empty /boot/firmware/amdgpu
with the network stubbed: amdgpu is not loaded until the fetch completes, attach succeeds once, and with the network
down the message names the missing file and the remedy. Test without laptop: all of the above. Test on laptop: B1
dmesg shows every Strix firmware loaded from /boot/firmware.

### A4. Userspace verification set on amd64 and the RX 7600
Scope: confirm mesa-dri radv/radeonsi/VAAPI options and the LLVM used on amd64 packages, libva and libva-utils,
vulkan-tools, mesa-demos, drm_info, ffmpeg with vaapi; headless RADV compute and radeonsi EGL smoke tests that need
no display; run them on amp001 (arm64 RX 7600) and on an amd64 host with llvmpipe as the baseline. Depends on:
none. Done when: the package list and options are fixed in the overlay, the mesa-dri build options are checked
(radv, radeonsi, VAAPI and -Dvideo-codecs=all from Makefile.common:82 are present in the built package, not only
in the ports Makefile), the smoke tests pass on the RX 7600 and emit JSONL. Test without laptop: all. Test on laptop: C1 and C2 reuse the same steps.

### A5. Live-image test kit and JSONL recorder (gpukit)
Scope: the stripped-down CloudBSD live image through the normal release flow with A1-A4 contents, acpidump,
devinfo, pciconf, backlight(8); a self-recording runner with a versioned JSON Schema, one object per step, the
fields listed in section 7; a one-shot boot entry that returns to the normal BE; a loader profile "first light"
(8a); each step marks itself pass/fail/skip/unreachable; man page gpukit(8), schema shipped and validated. Depends
on: A1, A2, A3, A4. Done when: the kit runs unattended on a fleet amd64 host (llvmpipe, no AMD GPU) and on amp001, the
output validates against the schema, and the image builds through the release job for amd64. Test without laptop:
all. Test on laptop: every B/C step is a kit step.

### A6. Strix delta list (reading task)
Scope: diff MIT amdgpu/DC/PM sources between drm_v6.12.110_2, drm_v6.14 and current upstream amdgpu for GC 11.5.0,
DCN 3.5, SMU 14.0.0, VCN 4.0.5, VPE 6.1, IPS/PSR/Replay and APU suspend; record candidate backports with file paths
and a one-line reason each; decide stay-on-6.12. Depends on: none. Done when: a reviewed list exists and the base
decision is recorded on the parent. Test: none (document).

### B1. First light: probe and KMS console on the eDP panel
Scope: boot the kit image in Hybrid BIOS mode with the first-light profile (IPS, PSR, Panel Replay off; verbose
attach); record IP versions, firmware names and sha256, VFCT presence, vram/gtt sizes, connector list and the
selected mode; the vt console must appear on eDP-1 at 2560x1600. Depends on: A1, A2, A3, A5. Done when: the kit
JSONL shows amdgpu attached with no error, the mode 2560x1600 on eDP-1, a screenshot-equivalent (fb readback hash)
recorded, and the box returned to the normal BE. Test without laptop: none possible (APU paths). Test on laptop:
as scoped; failure evidence is the attach step log (AMDGPU_ATTACH_STEP) and psp_wait_for diagnostics already in
the overlay.

### B2. APU memory and ACPI evidence
Scope: from the B1 acpidump read ATIF, ATCS, VFCT, LPS0 presence and the UMA carve-out; compare two BIOS UMA
settings if present; record backlight devices and whether acpi_video(4) also attached; decide the DMI quirk entry if
the panel needs one. Depends on: B1. Done when: a table of the ACPI objects, the carve-out and GTT sizes, and
the backlight path is recorded, and brightness steps through backlight(8) are confirmed by the kit. Test without
laptop: parsing of a saved acpidump (unit test with the laptop's tables once captured). Test on laptop: the kit
steps backlight up/down and reads the ATIF/ATCS dmesg lines.

### C1. Vulkan and OpenGL on the 890M
Scope: RADV (vulkaninfo device name gfx1150/STRIX1, vkcube offscreen, compute), radeonsi (eglinfo, glmark-type
run), a Wayfire session on eDP-1 as on the RX 7600. Depends on: B1, A4. Done when: the kit records RADV and
radeonsi device strings, the smoke tests pass, and a compositor session runs on the panel. Test without laptop: the
same steps on the RX 7600. Test on laptop: as scoped.

### C2. Video decode and encode on VCN 4.0.5
Scope: vainfo profiles, short decode and encode runs of H.264, HEVC and AV1 through VAAPI; record frame rates.
Depends on: C1. Done when: vainfo lists the profiles and the transcode runs complete with checksums. Test without
laptop: the same on VCN 4.0.4 (RX 7600). Test on laptop: as scoped.

### C3. s2idle suspend and resume (amdgpu side)
Scope: with kern.power.suspend set to the suspend-to-idle type, N cycles with the iGPU only and N with the RTX 5070
module present (NVIDIA driver loaded or not, both recorded); confirm the s0ix path is taken (amdgpu_acpi_is_s0ix_active
true, DMUB display off); a kit step logs pm_suspend_target_state and the s0ix flag at amdgpu suspend entry, first run
on the RX 7600 before the laptop, to show the order of the power_suspend event and the amdgpu suspend method and the panel comes back; residency counters when exposed. Depends on: B1 and the platform
sleep work. Done when: N consecutive cycles pass in both configurations with the panel restored and no amdgpu
errors. Test without laptop: fw_suspend (S3-style) cycles on the RX 7600 prove only the generic path. Test on laptop:
as scoped.

### C4. Panel power features, one at a time
Scope: re-enable IPS (default DMUB mode), PSR, Panel Replay, VRR, ABM each as its own kit step from the first-light
profile, with a hang detector (watchdog step that fails the test on no progress). Depends on: C1. Done when: each
feature has a recorded pass or a reproducible failure with the amdgpu_dcdebugmask bit that avoids it, and the shipped default
profile for this DMI id is chosen. Test without laptop: none (DCN 3.5 only). Test on laptop: as scoped.

### C5. iGPU/dGPU seam
Scope: eDP ownership in Hybrid mode (iGPU) recorded; dma-buf import on the amdgpu side (drm prime) proven with a
second DRM device; two-KMS-device compositor handling; the agreed neutral buffer-export interface from the native
NVIDIA stack consumed for scan-out of a dGPU-rendered client on the panel; both devices suspend/resume together (C3
second configuration). Depends on: C1, the NVIDIA buffer-export interface. Done when: a client rendered on the RTX
5070 appears on the iGPU panel and the kit records it. Test without laptop: amdgpu prime import/export between two
processes on the RX 7600; two-device compositor logic with llvmpipe as the second device. Test on laptop: as scoped.

### C6. USB-C DP alt mode and USB4 displays (conditional)
Scope: first observe whether a side-port USB-C display works with no host software (PD controller alone); then
thunderbolt(4) loaded as a module with DPIA in DC; record suspend/resume regressions it causes. Depends on: B1.
Done when: a USB-C display works, or the gap (Type-C/PD manager, thunderbolt(4) suspend) is written up with
evidence. Test without laptop: none. Test on laptop: as scoped.

### C7. Strix backports and regression run
Scope: apply the A6 candidates as overlay patches, rerun the RX 7600 kit on amp001 and the laptop kit, arm64 build
check. Depends on: A6, A5, B1. Done when: no regression on the RX 7600, the laptop kit is at least as green, arm64
builds.

## 8a. Knobs, accepted values and man pages

Writable knobs this plan sets or adds. Knobs owned by us (gpufw.conf, gpukit run.json, our overlay patch) are strictly
validated: anything outside the table is rejected, never clamped, and the accepted set is exported as <knob>_values.
Knobs owned by upstream amdgpu or FreeBSD are plain loader tunables the driver does not validate against this table;
the kit validates the profile against the accepted-value table (a finite set or a described range) before writing
loader.conf, and after load reads each tunable back (sysctl compat.linuxkpi.<name>) and fails if it is absent or
differs. The names below are the first argument of module_param_named, with the amdgpu_ prefix the Makefile adds.

| Knob | Owner | Accepted values | First-light value |
|---|---|---|---|
| compat.linuxkpi.amdgpu_dcdebugmask (loader tunable, uint) | upstream amdgpu (amdgpu_drv.c:915) | bitmask; bits used here: 0x10 DC_DISABLE_PSR, 0x200 DC_DISABLE_PSR_SU, 0x400 DC_DISABLE_REPLAY, 0x800 DC_DISABLE_IPS, 0x1000 DC_DISABLE_IPS_DYNAMIC (include/amd_shared.h:279-331); the kit accepts only bits named in that enum and refuses others with the valid bits listed | 0xc10 |
| compat.linuxkpi.amdgpu_dcfeaturemask (uint) | upstream (amdgpu_drv.c:908) | bitmask from enum DC_FEATURE_MASK in include/amd_shared.h, kit-validated | unset (default) |
| compat.linuxkpi.amdgpu_dpm, amdgpu_aspm (int) | upstream (:394, :411) | {-1 auto, 0 off, 1 on} | -1 |
| compat.linuxkpi.amdgpu_runpm (int) | upstream (:421) | {-2, -1, 0, 1, 2} as in the PARM_DESC | 0 on an APU (no PX) |
| compat.linuxkpi.amdgpu_gttsize (int, MiB) | upstream (:315) | -1 auto, or 256..(physical RAM in MiB), kit-validated | -1 |
| compat.linuxkpi.amdgpu_verbose_attach (int) | our overlay patch | {0, 1} | 1 in the kit, 0 shipped |
| kern.power.suspend (string) | FreeBSD (subr_power.c:177) | one of kern.power.supported_stype | the suspend-to-idle name |
| gpufw.conf: source | A3 | https URL of a linux-firmware tree, exactly one; it supplies blobs only, never the manifest | the kernel.org tree |
| gpufw.conf: target_dir | A3 | an absolute path that exists and is not a symlink; default /boot/firmware | /boot/firmware |
| gpukit run.json: profile | A5 | {first-light, default, feature:<ips|psr|replay|vrr|abm>} | first-light |
| gpukit run.json: cycles (s2idle) | A5 | integer 1..1000 | 10 |

Constants, not knobs: the hash is sha256 and the kit always returns to the normal BE after a run (a run.json that
carries return_be or verify is rejected by the schema). Changing either is a code change with its own review.

Man pages: gpufw(8), gpufw.conf(5), gpukit(8), dcfpcheck(1), plus the loader.conf profile documented in a
cloudbsd-amdgpu(7) page that lists the tunables above with the same tables. READMEs carry our date-based version,
no Track numbers.

## 9. Open questions for Mark (with recommendations)

1. Baseline: stay on 6.12-lts (now drm_v6.12.110_2) with backports, or move to the drm_v6.14 tag (master, no lts
   branch)? Recommend: stay on 6.12-lts; the RX 7600, arm64 patches and i915 depend on it, and 6.14 has no upstream
   lts branch to follow.
2. First-light profile: ship with IPS, PSR and Panel Replay off (amdgpu_dcdebugmask 0xc10) and re-enable per verified
   feature (C4)? Recommend: yes.
3. Firmware: pre-fetched into the live image at build on the builder (fetched, hash-verified, never committed) plus
   devd auto-fetch on the installed system? Recommend: yes, both.
4. Fetch policy: manifest committed in the repo is the only authority; "latest" exists only as a manifest-regeneration
   command whose output is a reviewed change (no runtime channel). Recommend: yes.
5. NVIDIA seam: which buffer-export interface does the native NVIDIA stack offer for iGPU scan-out (dma-buf-like fd,
   Vulkan external memory, other)? Recommend: define one neutral interface in the shared GPU tooling before C5.
6. USB-C displays: in scope for first light? Recommend: no; C6 after the panel works, and thunderbolt(4) only as a
   module.
7. BIOS mode on the laptop: Hybrid first (iGPU owns the panel, the dGPU offloads), Discrete ("NVIDIA GPU-Only",
   iGPU disabled) only for the NVIDIA work? Recommend: yes; Discrete mode has no amdgpu content.
8. Is there an amd64 fleet host with any AMD GPU for the amd64 DC_FP and load proof? None was enumerated here.
   Recommend: if none, accept that B1 is the first amd64 AMD load and keep A1/A2 as build-and-scan only.
9. Sleep: the platform s2idle work (LPS0, EC, wake sources) is owned by the sleep program; may C3 land after it, with
   fw_suspend cycles on the RX 7600 earlier? Recommend: yes.
10. Brightness hotkeys: if they turn out to need ATIF notifies, is a linuxkpi ACPI-notify addition (AMD/Intel path)
    acceptable? Recommend: yes, small and BSD-side only.

## Sources (public)
- https://github.com/freebsd/drm-kmod/branches/all and https://github.com/freebsd/drm-kmod/tags (branches: master,
  6.12-lts, 6.6-lts, 6.1-lts, 5.15-lts, 5.10-lts; tags drm_v6.12.110_2, drm_v6.13, drm_v6.14)
- https://github.com/freebsd/drm-kmod/commits/master ("Reduce diff with Linux 6.14 [FreeBSD]")
- https://releases.llvm.org/17.0.1/docs/AMDGPUUsage.html (gfx1150, gfx1151 rows)
- https://docs.mesa3d.org/relnotes/24.0.0.html, https://docs.mesa3d.org/relnotes/24.2.0.html (gfx11.5 entries)
- https://community.frame.work/t/how-do-i-disable-onboard-graphics/86406 (BIOS "NVIDIA Mux": Hybrid / Discrete)
- https://community.frame.work/t/fw16-rtx-5070-rear-usb-c-stopped-detecting-displays-across-reboots-only-a-full-power-off-fixed-it/85601
- https://frame.work/products/laptop16-graphics-module-nvidia-geforce-rtx-5070 and
  https://frame.work/blog/introducing-the-new-framework-laptop-16-with-nvidia (HTTP 408 on fetch; not read)
- https://phoronix.com/review/framework-laptop-16-2026 (search snippet only; page returned 403)
- https://www.phoronix.com/review/amd-radeon-890m-rdna35/2
- https://www.phoronix.com/news/AMDGPU-ISP-4.x-Linux-6.11
- https://www.phoronix.com/news/AMD-DMCUB-Firmware-RDNA3.5
- https://go.mail-archive.com/ubuntu-bugs@lists.ubuntu.com/msg6226549.html (890M [1002:150e] rev c1; 6.17 probe -22 report)
- https://docs.kernel.org/gpu/amdgpu/apu-asic-info-table.html (404 at fetch time; the Strix IP row stays public-snippet only)
- https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git (firmware source named in drm-kmod-firmware README)
