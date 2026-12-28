#!/bin/sh
# gpufw-fetch.sh URL DEST: the fetcher strix-amdgpu hands to gpufw (gpufw(8): exit 0 the file is
# in DEST, 2 the source has no such file, anything else the transfer failed). It goes through the
# fetch provider, so a test provider or a mirror named by STRIX_FW_SRC_TEMPLATE (an address with
# @NAME@ for the file name) replaces the address in the manifest.
# SPDX-License-Identifier: BSD-2-Clause
set -u
EXIT_TRANSFER_FAILED=1   # gpufw(8): any status but 0 and 2 is a failed transfer
PROG=strix-amdgpu
LIBEXEC=$(cd "$(dirname "$0")" && pwd) || exit $EXIT_TRANSFER_FAILED
SHARE=$(dirname "$(dirname "$LIBEXEC")")/share/strix-amdgpu
FETCH_MAX_BYTES=2147483648   # gpufw's own size limit applies first
[ $# -eq 2 ] || { echo "usage: gpufw-fetch.sh URL DEST" >&2; exit $EXIT_TRANSFER_FAILED; }
. "$LIBEXEC/lib.sh"
load_provider fetch fetch
_url=$1
if [ -n "${STRIX_FW_SRC_TEMPLATE:-}" ]; then
	_url=$(printf '%s\n' "$STRIX_FW_SRC_TEMPLATE" | sed "s|@NAME@|$(sed_escape "${1##*/}")|g")
fi
fetch_url "$_url" "$2" "$FETCH_MAX_BYTES"
_rc=$?
[ $_rc -eq 0 ] && exit 0
[ $_rc -eq "$FETCH_SOURCE_MISSING" ] && exit "$FETCH_SOURCE_MISSING"
# a transfer the size limit stopped (SIGXFSZ) ends this run the same way, so gpufw names the file oversize;
# any other failure, a signal included, is a failed transfer. The status a shell reports for SIGXFSZ is asked of a shell.
_size_limit_status=$(sh -c 'kill -s XFSZ $$' >/dev/null 2>&1; echo $?)
[ $_rc -eq "$_size_limit_status" ] && kill -s XFSZ $$
exit $EXIT_TRANSFER_FAILED
