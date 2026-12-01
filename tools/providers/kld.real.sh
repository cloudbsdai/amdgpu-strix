# shellcheck shell=sh
# kld provider (real): will kldload the verified amdgpu module. Not written yet, so it
# refuses instead of pretending to load anything.
kld_load() {
	ERR_MSG="loading the amdgpu module is not implemented in this pre-release; nothing was loaded"
	ERR_NEXT="stay on the firmware framebuffer, or install a release that includes the loader"
	feedback "$ERR_MSG." "$ERR_NEXT"
	exit 3
}
