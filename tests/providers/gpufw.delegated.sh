#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test stand-in for gpufw run by doas: with DOAS_USER set it refuses --from and --fetcher the way gpufw does for a
# root run on behalf of another user (status 2, nothing runs); without it, it runs the real gpufw
# ($STRIX_GPUFW_REAL). The call is logged first, as gpufw.trace.sh does.
echo "gpufw $*" >> "$STRIX_SEQ_LOG"
# A staged --manifest would mask an inherited caller override.
[ -z "${GPUFW_MANIFEST:-}" ] || exit 2
if [ -n "${DOAS_USER:-}" ]; then
	for _a in "$@"; do
		case $_a in
		--from|--from=*|--fetcher|--fetcher=*) echo "gpufw: $_a is refused when gpufw runs as root for another user" >&2; exit 2 ;;
		esac
	done
fi
exec python3 -I -B "$STRIX_GPUFW_REAL" "$@"
