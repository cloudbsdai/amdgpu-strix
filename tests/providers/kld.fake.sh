# shellcheck shell=sh
# test provider: a kernel that remembers what was loaded. kld_loaded answers from a marker
# file, kld_load records the load in the sequence log and the load log, then sets the
# marker, so a second run can be seen not to load again. Nothing is really loaded.
kld_check() { return 0; }
kld_loaded() { [ -f "$STRIX_KLD_STATE" ]; }
kld_load() {
	echo "kldload amdgpu" >> "$STRIX_SEQ_LOG"
	echo loaded >> "$STRIX_KLD_LOG"
	: > "$STRIX_KLD_STATE"
	return 0
}
