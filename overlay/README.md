Overlay change for the base bump of drm-612-kmod to drm_v6.12.110_2.

This belongs to the ports overlay repository (cloudbsd-ports-overlay), not to
this one. It is reproduced here so the change travels with the findings that
justify it.

Apply it from the root of the overlay checkout:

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
four amdgpu patches apply everywhere; the three aarch64 patches turn on the display core's
floating point code for arm64 and are applied only there. Each patch is checked with a dry
run first; one that does not apply stops the build with its name.

The four amdgpu patch files carry short names here (`patch-amdgpu-*.diff`); they are the
same patches as the port's `patch-drivers_gpu_drm_amd_amdgpu_*` files.
