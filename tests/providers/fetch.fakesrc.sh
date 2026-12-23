# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test provider: firmware (.bin) comes from $FAKE_SRC by the last part of the URL, so a test
# controls every case by what that directory holds; anything else (the module and its index)
# goes through the real fetch(1), which the tests point at file:// URLs. STRIX_NET_DOWN makes
# every transfer fail. Returns 0 (file in DEST) or 1.
fetch_url() { # fetch_url URL DEST MAXBYTES
	[ -z "${STRIX_NET_DOWN:-}" ] || return 1
	case $1 in
	*.bin) [ -f "$FAKE_SRC/${1##*/}" ] || return 1; cp "$FAKE_SRC/${1##*/}" "$2" ;;
	*) capped_fetch "$1" "$2" "$3" ;;
	esac
}
