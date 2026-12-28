# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# fetch provider: fetch(1). https:// and file:// only. The download is capped
# by capped_fetch (lib/archive.sh), so a hostile server cannot fill the disk.
# Returns 0, FETCH_SOURCE_MISSING for a missing source, or nonzero when the transfer failed or was cut off by the cap.
fetch_url() { # fetch_url URL DEST MAXBYTES
	capped_fetch "$1" "$2" "$3"
}
