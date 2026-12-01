# Report: Track #2297 initial investigation

## Read
/home/mlapointe/work/gb10/briefs/amdgpu-2297-plan.md; /home/mlapointe/rx7600/{REPRODUCE.md,RESULT.md,drmbuild.sh,patches/};
drm-kmod MIT sources (amd/amdgpu/Makefile, kconfig.mk, linuxkpi_version.mk, amdgpu_discovery.c, amdgpu_drv.c, amdgpu_psp.c,
psp_v13_0.c, psp_v14_0.c, gfx_v11_0.c, mes_v11_0.c, sdma_v6_0.c, vpe_v6_1.c, amdgpu_acpi.c, amdgpu_dm.c, amdgpu_smu.c);
drm-kmod-firmware-20260519 (Makefile, file list); /usr/ports graphics/drm-*-kmod, mesa-dri, gpu-firmware-amd-kmod, Mk default
versions; Mesa 26.3 branchpoint distfile (amd_family.h only, extracted into tmp/); public web search results.

Note: the first-pass "Could not determine", "Top 5 risks" and numbered work-package list were superseded by the
refinement below and PLAN.md section 8 and are removed. The only work-package scheme is A1-C7 (PLAN.md section 8).
Remaining open items are listed under "Still open".

## Refinement (second reader)

Verified against the tree (grep/sed ranges only): LINUXKPI_VERSION_NUMBER 61200 and the drm_v6.12.110_1 pin
(REPRODUCE.md:34, ports Makefile.version); PCI class match CHIP_IP_DISCOVERY (amdgpu_drv.c:2186-2198); GC 11.5.0/1/2
branches in amdgpu_discovery.c (1850, 1904, 2201, 2374, 2761, 2786); PSP 14.0.0 (amdgpu_psp.c:224, discovery
2006/2071/2971) with psp_14_0_0_toc/ta from psp_v13_0.c:58-59; SMU 14.0.0/1/4 (amdgpu_smu.c:733-735), no smu_14_0_0
firmware (smu_v14_0.c declares only 14_0_2/3); VCN 4.0.5 (discovery 2347, 2425); VPE 6.1.0/1 (1951, 2255, 2410);
DCN 3.5.0/3.5.1 (discovery 2125, amdgpu_dm.c 1283-5087; resource/dcn35 and dcn351 present, no dcn36); firmware names
gc_11_5_0_{pfp,me,mec,rlc} (gfx_v11_0.c:111-114), gc_11_5_0_imu (imu_v11_0.c:40), mes_2/mes1 (mes_v11_0.c:51-52),
sdma_6_1_0, vpe_6_1_0, dcn_3_5_dmcub; all 15 Strix files present in drm-kmod-firmware-20260519/amdgpukmsfw-files.
ACPI build wiring: amd/amdgpu/Makefile:1169-1170 (amdgpu_acpi.c when KCONFIG has ACPI*), kconfig.mk sets ACPI on amd64 and
aarch64 and DRM_AMD_DC_FP on amd64 (:80) and, through our overlay patch b3-dc-fp-aarch64.diff, on aarch64 (:59-61).

Corrected: IMU firmware is requested by imu_v11_0.c, not gfx_v11_0.c. The "LinuxKPI symbols not determinable"
claim: every suspect is present in /usr/src/sys/compat/linuxkpi (BSD-2-Clause), several suspects are not called by
amdgpu at all; the gap is semantic (ACPI notify delivery for ATIF) plus the unbuilt amd64 link. The Framework mux:
a BIOS "NVIDIA Mux" with Hybrid (panel on iGPU) and Discrete (iGPU fully disabled) modes, no "Advanced Optimus"
mode found; community source, Framework pages returned 408. Mesa/LLVM minimums from release notes: LLVM 17.0.1,
Mesa 24.0 first gfx11.5 bits, 24.2 ACO series (first pass said LLVM 18 from memory).

Resolved OPEN items: (1) newer drm-kmod: no 6.13+ branch; tags drm_v6.13 and drm_v6.14 on master, 6.12-lts head is
drm_v6.12.110_2 (we pin _1). (2) Firmware path: linuxkpi request_firmware -> firmware(9) -> kldload by image name,
then /boot/firmware/<imagename> (subr_firmware.c:267-299); the fetch tool writes files, no kmods. (3) s2idle (expected, not yet shown):
FreeBSD has POWER_STYPE_SUSPEND_TO_IDLE and kern.power.suspend; linuxkpi linux_acpi.c:120-150 maps it to
pm_suspend_target_state = PM_SUSPEND_TO_IDLE, which amdgpu_acpi_is_s0ix_active (amdgpu_acpi.c:1514, test at :1517) tests;
C3 logs both at suspend entry, first on the RX 7600.
(4) DC_FP on dcn35: confirmed unguarded dml_init_instance at dcn35_resource.c:1972 and dcn351_resource.c:1950
(same class as the dcn321 fix); dml2_wrapper and dcn35_fpu are guarded. (5) Backlight: linuxkpi maps
backlight_device_register to backlight(9), acpi_video_backlight_use_native is always true. (6) USB4: thunderbolt(4)
exists on amd64 with a generic USB4 NHI match, disabled in GENERIC for suspend/resume breakage; no Type-C/PD manager.
(7) IPS: DCN 3.5 defaults to IPS2-in-off; first light disables it (amdgpu_dcdebugmask 0x800). (8) Module params are
compat.linuxkpi.amdgpu_<name> tunables, <name> being the module_param_named first argument (dcdebugmask, dcfeaturemask,
ppfeaturemask, dpm, aspm, runpm, gttsize, verbose_attach).

Still open: exact PCI ID and IP versions on the laptop (public snippet only; class match makes the ID moot);
Framework wiring from official docs; whether acpi_video(4) competes with amdgpu's backlight on this DSDT; an amd64
fleet host with an AMD GPU; the native NVIDIA buffer-export interface. (The mesa Makefile.common:82 -Dvideo-codecs=all line is now read; the built-package option check is in A4.)

Work packages, critical-path order: A1 base bump to 6.12.110_2 and amd64 build-only with nm -u; A2 DC_FP audit and
fix dcn35/dcn351/dml2 (dcfpcheck tool); A3 gpufw firmware fetch tool and manifest (/boot/firmware files, no runtime latest channel); A4
userspace verification on amd64 and the RX 7600; A5 live-image test kit and JSONL recorder (gpukit); A6 Strix delta
list; B1 first light, KMS console on eDP (first laptop milestone); B2 APU memory and ACPI evidence; C1 Vulkan and
OpenGL; C2 video VCN 4.0.5; C3 s2idle; C4 panel power features one at a time; C5 iGPU/dGPU seam; C6 USB-C/USB4
(conditional); C7 backports and regression. Dependencies and done-when items are in PLAN.md section 8 (A5 depends on A1-A4). Knob tables and man pages in PLAN.md section 8a.
