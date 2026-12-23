# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test provider: writes the address it was asked for into the destination, and ends with the status in
# $STRIX_ECHO_STATUS (default 0), so a test can read what the fetcher shim asked for and how it reports a status.
fetch_url() { # fetch_url URL DEST MAXBYTES
	printf '%s\n' "$1" > "$2"
	return "${STRIX_ECHO_STATUS:-0}"
}
