# shellcheck shell=sh
# panel provider (real): will read the attach result from the kernel message buffer. Not
# written yet, so it refuses instead of reporting a panel state it did not read.
panel_state() {
	die 3 "checking the panel is not implemented in this pre-release; no panel state was read" "install a release that includes the panel check"
}
