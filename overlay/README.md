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
