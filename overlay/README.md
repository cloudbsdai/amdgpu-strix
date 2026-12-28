Overlay change for the base bump of drm-612-kmod to drm_v6.12.110_2.

To update the drm-612-kmod port, apply the pin bump from the root of the
ports overlay checkout:

    git apply drm-612-kmod-pin-bump.diff

Files it touches, all under graphics/drm-612-kmod/:

  Makefile.version   the pin: DRM_KMOD_GH_TAGNAME moves from drm_v6.12.110_1
                     to drm_v6.12.110_2. DISTVERSION does not move: upstream
                     kept it at 6.12.110 and only re-cut the tag.
  Makefile           PORTREVISION 4 -> 5.
  distinfo           the new distfile's timestamp, sha256 and size.

Why these values: see docs/base-update.md section 2. The sha256 and the size were
taken from a fetch of the port's own master site URL
(https://codeload.github.com/freebsd/drm-kmod/tar.gz/drm_v6.12.110_2), and
the port's checksum check was run against the result and passed.

drm-612-kmod-pin-bump.diff is the patch.

The module build in this package does not use the port. It applies the same overlay patches
itself, from `patches/`, in the order and for the architectures listed in `series` (one
line per patch: file, strip level, `all` or a machine architecture such as `aarch64`). The
eight patches for all architectures include four amdgpu port patches,
`patch-dcn401-mcache-fp.diff`, which guards the call into DML2.1 mcache programming
on DCN 4.0.1, and three DC_FP guards (`patch-dcn32-patch-dpm-table-fp.diff`,
`patch-dcn35-dml-init-fp.diff`, `patch-dcn351-dml-init-fp.diff`) that put a floating-point
call between `DC_FP_START()` and `DC_FP_END()`; `tests/test-dcfp-patches.sh` checks each
of them against a source excerpt. The aarch64-only patches enable display-core floating point
and guard two more calls on arm64. The build dry-runs each patch first and reports
its name if it fails. To replay the full series on both architectures with a local
copy of the pinned archive, set `STRIX_TEST_DRM_ARCHIVE` to its path and run `make test`.

The four amdgpu patch files carry short names here (`patch-amdgpu-*.diff`); they are the
same patches as the port's `patch-drivers_gpu_drm_amd_amdgpu_*` files.
