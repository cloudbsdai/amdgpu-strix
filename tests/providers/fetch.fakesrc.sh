# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test provider: firmware (.bin) comes from $FAKE_SRC by the last part of the URL, so a test
# controls every case by what that directory holds; anything else (the module and its index)
# goes through the real fetch(1), which the tests point at file:// URLs. STRIX_NET_DOWN makes
# every transfer fail. Returns 0 (file in DEST) or FETCH_SOURCE_MISSING for an absent file, else 1.
fetch_url() { # fetch_url URL DEST MAXBYTES
	[ -z "${STRIX_NET_DOWN:-}" ] || return 1
	case $1 in
	*.bin)
		# FAKE_FETCH_LOG names a file that gets one line per firmware transfer; FAKE_FETCH_FAIL_AFTER=N makes
		# every transfer after the Nth fail, as a link that is too slow does (it counts in the log, so it needs it)
		[ -z "${FAKE_FETCH_FAIL_AFTER:-}" ] || [ -n "${FAKE_FETCH_LOG:-}" ] || { echo "FAKE_FETCH_FAIL_AFTER needs FAKE_FETCH_LOG" >&2; return 1; }
		[ -z "${FAKE_FETCH_LOG:-}" ] || echo "${1##*/}" >> "$FAKE_FETCH_LOG"
		if [ -n "${FAKE_FETCH_FAIL_AFTER:-}" ] && [ "$(wc -l < "$FAKE_FETCH_LOG" | tr -d ' ')" -gt "$FAKE_FETCH_FAIL_AFTER" ]; then return 1; fi
		[ -f "$FAKE_SRC/${1##*/}" ] || return "$FETCH_SOURCE_MISSING"; cp "$FAKE_SRC/${1##*/}" "$2" ;;
	*) capped_fetch "$1" "$2" "$3" ;;
	esac
}
