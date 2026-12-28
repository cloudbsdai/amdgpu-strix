# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# test provider: fetch(1) after a pause, so two runs can overlap.
fetch_url() {
	sleep "${STRIX_SLOW_SECS:-1}"
	case $1 in https://*|file://*) ;; *) return 1 ;; esac
	_blocks=$(( ($3 + 511) / 512 + 2 ))
	( ulimit -f "$_blocks" 2>/dev/null; fetch -q -T 30 -o "$2" "$1" ) >/dev/null 2>&1
}
