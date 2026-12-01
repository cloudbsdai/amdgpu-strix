# shellcheck shell=sh
# kmod provider (real): will build amdgpu.ko from SRCDIR against the running kernel and
# install into /boot/modules. The build is not written yet, so it refuses.
kmod_dir() { printf '%s\n' "$R/boot/modules"; }
kmod_build() {
	say "building the module from source is not available yet; no module was built or installed" >&2
	return 3
}
