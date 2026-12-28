# shellcheck shell=sh
# archive.sh: the two checks every downloaded archive gets, written once. The
# build inlines this file into install.sh (which runs before the package is on
# disk) and installs it next to lib.sh for the strix-amdgpu tool.
# SPDX-License-Identifier: BSD-2-Clause

# archive_listing_ok ARCHIVE: succeed only when every name is a plain relative
# path (no absolute, no "..", no odd characters) and no entry is a link, device
# or fifo. On refusal ARCHIVE_WHY says which.
archive_listing_ok() {
	ARCHIVE_WHY=
	tar -tf "$1" 2>/dev/null | grep -Eqv '^[A-Za-z0-9._+-][A-Za-z0-9._/+-]*$' && { ARCHIVE_WHY="a name is absolute or has odd characters"; return 1; }
	tar -tf "$1" 2>/dev/null | grep -Eq '(^|/)\.\.(/|$)' && { ARCHIVE_WHY="a name climbs out with .."; return 1; }
	tar -tvf "$1" 2>/dev/null | cut -c1 | grep -Eq '[lhcbps]' && { ARCHIVE_WHY="an entry is a link, device or fifo"; return 1; }
	return 0
}

# capped_fetch URL DEST MAXBYTES: fetch(1) with the file size capped at the
# expected size plus a little, so a hostile server cannot fill the disk. Fails
# when the transfer failed; a transfer cut off by the cap fails with a status
# above 128.
FETCH_SOURCE_MISSING=2
FILE_LIMIT_UNIT=512 FILE_LIMIT_SLACK=2 FETCH_TIMEOUT_DEFAULT=30
capped_fetch() {
	case $1 in https://*|file://*) ;; *) return 1 ;; esac
	_fetch_error=$( ( ulimit -f $(( ($3 + FILE_LIMIT_UNIT - 1) / FILE_LIMIT_UNIT + FILE_LIMIT_SLACK )) 2>/dev/null; LC_ALL=C fetch -q -T "${STRIX_FETCH_TIMEOUT:-$FETCH_TIMEOUT_DEFAULT}" -o "$2" "$1"  ) 2>&1 >/dev/null) && return 0
	_fetch_status=$?
	case "$1:$_fetch_error" in
	https://*": Not Found"|file://*": No such file or directory") return "$FETCH_SOURCE_MISSING" ;;
	esac
	[ "$_fetch_status" -ne "$FETCH_SOURCE_MISSING" ] || return 1
	return "$_fetch_status"
}
