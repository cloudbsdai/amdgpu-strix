# shellcheck shell=sh
# kmod provider (real, not written yet): will build amdgpu.ko from SRCDIR
# against the running kernel and install into /boot/modules.
kmod_dir() { printf '%s\n' "$R/boot/modules"; }
kmod_build() { return 3; }
