#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# strix-amdgpu installer for a FreeBSD 16-CURRENT live disk (Radeon 890M).
#   fetch -qo - URL/install.sh | sh -s -- [--yes] [--dry-run | --uninstall]
# Needs root. Checks the laptop, downloads the package, verifies it, installs.
set -u
URL=${STRIX_URL:-@URL@}
VERSION=@VERSION@
PKG=strix-amdgpu-$VERSION.tar
PKG_SIZE=@PKG_SIZE@
PKG_SHA256=@PKG_SHA256@
PATH=$PATH:/sbin:/usr/sbin:/usr/local/sbin
ROOT=${STRIX_ROOT:-}
while [ "${ROOT%/}" != "$ROOT" ]; do ROOT=${ROOT%/}; done
# the archive checks shared with the strix-amdgpu tool (tools/lib/archive.sh), inlined by the build
@ARCHIVE_LIB@
@PYTHON_LIB@
fail() { echo "strix-amdgpu: $1" >&2; [ -n "${2:-}" ] && echo "next: $2" >&2; exit "${3:-1}"; }

mode=install consent= dry= testdev=
for a; do
	case $a in
	--yes|-y) consent=yes ;;
	--dry-run|-n) dry=1 ;;
	--uninstall) mode=uninstall ;;
	--test-device) testdev=--test-device ;;
	-h|--help) echo "usage: fetch -qo - URL/install.sh | sh -s -- [--yes] [--dry-run | --uninstall | --test-device]"; exit 0 ;;
	*) fail "unknown option $a" "use --dry-run, --uninstall or --test-device" 2 ;;
	esac
done
TOOL=$ROOT/usr/local/sbin/strix-amdgpu
[ "$(uname -s)" = FreeBSD ] || fail "this installer is for FreeBSD 16-CURRENT" "boot the FreeBSD live disk" 3
uid=${STRIX_UID:-$(id -u)}
[ -n "$dry" ] || [ -n "$ROOT" ] || [ "$uid" = 0 ] || fail "must run as root" "run again as root: su root -c 'fetch -qo - $URL/install.sh | sh'" 3

if [ $mode = uninstall ]; then
	[ -x "$TOOL" ] || { echo "strix-amdgpu: nothing to uninstall"; exit 0; }
	exec "$TOOL" ${dry:+--dry-run} uninstall
fi

if [ -n "${STRIX_PCI_FILE:-}" ]; then pci=$(cat "$STRIX_PCI_FILE"); else pci=$(pciconf -l 2>/dev/null); fi
printf '%s\n' "$pci" | grep -Eq 'class=0x03[0-9a-f]{4}.*vendor=0x1002' ||
	fail "no AMD GPU found; this installer is for machines with a Radeon 890M (Strix Point)" "nothing to do on this machine" 3

case $URL in https://*|file://*) ;; *) fail "STRIX_URL must start with https:// or file://" "unset STRIX_URL" 2 ;; esac
case $ROOT in *[!A-Za-z0-9._/+-]*|-*) fail "unsafe STRIX_ROOT" "use a plain directory path" 2 ;; esac
require_python "$ROOT" "$mode" "$dry" "$consent" || exit 3
W=$(mktemp -d "${TMPDIR:-/var/tmp}/strix-install.XXXXXX") || fail "cannot create a work directory" "set TMPDIR to a writable directory"
trap 'rm -rf "$W"' EXIT INT TERM HUP

capped_fetch "$URL/$PKG" "$W/pkg.tar" "$PKG_SIZE"
rc=$?
[ $rc -le 128 ] || fail "the package is larger than expected; refused" "run again; if it repeats, the server is not serving this release" 4
[ $rc -eq 0 ] ||
	fail "cannot download $URL/$PKG" "if this machine has no network, copy the release directory to a disk and run: STRIX_URL=file:///path/to/release sh install.sh" 5
[ "$(wc -c < "$W/pkg.tar" | tr -d ' ')" = "$PKG_SIZE" ] || fail "the package is the wrong size (truncated or oversized); refused" "run again" 4
[ "$(sha256 -q "$W/pkg.tar")" = "$PKG_SHA256" ] || fail "the package failed its sha256 check; refused" "run again; if it repeats, the server is not serving this release" 4
archive_listing_ok "$W/pkg.tar" || fail "the package is not safe to unpack ($ARCHIVE_WHY); refused" "do not retry; keep the output of tar -tvf on the downloaded package and report it" 4
mkdir "$W/pkg" && tar -xf "$W/pkg.tar" -C "$W/pkg" --no-same-owner || fail "the package does not unpack" "run again" 4
[ -z "$(find "$W/pkg" -name '*[!A-Za-z0-9._+-]*')" ] && [ -z "$(find "$W/pkg" ! -type f ! -type d)" ] || fail "the package holds unsafe files; refused" "report this" 4

"$W/pkg/usr/local/sbin/strix-amdgpu" ${dry:+--dry-run} ${testdev:+--test-device} --url "$URL" install
