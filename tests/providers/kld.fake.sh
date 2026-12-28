# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test provider: a kernel that remembers what was loaded. kld_loaded answers from a marker
# file, kld_load records the load in the sequence log and the load log, then sets the
# marker, so a second run can be seen not to load again. kld_check refuses a load while the
# firmware of the installed card is not verified, as the real provider does. Nothing is really loaded.
kld_check() {
	fw_check_dir "$FWDIR" || die 3 "firmware is not verified:$FW_DESC" "strix-amdgpu firmware"
}
kld_loaded() { [ -f "$STRIX_KLD_STATE" ]; }
kld_load() {
	echo "kldload amdgpu" >> "$STRIX_SEQ_LOG"
	echo loaded >> "$STRIX_KLD_LOG"
	: > "$STRIX_KLD_STATE"
	return 0
}
