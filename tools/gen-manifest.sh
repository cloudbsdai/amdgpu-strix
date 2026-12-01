#!/bin/sh
# gen-manifest.sh: write the firmware lines of devices.manifest from the real files
# at a pinned linux-firmware commit. The pinned hashes are never typed by hand.
# SPDX-License-Identifier: BSD-2-Clause
#
#   gen-manifest.sh --commit SHA [--manifest FILE] [--url-template URL] [--from-dir DIR] [--out FILE]
#
# The file names come from the manifest given (default firmware/devices.manifest): every
# "file" and "optional" line names a firmware file. Each one is downloaded from URL (the
# template must hold both @COMMIT@ and @NAME@; one without @COMMIT@ is refused) or read from DIR, and its size and sha256 are written
# into a new manifest, with "revision" and the "fwsource" lines set to the commit and
# template. A required file that cannot be fetched fails the run; an optional file the
# source does not have is left out and reported on stderr. Nothing is written until every
# file is in hand. Fetched files are deleted; firmware is never kept or committed.
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
set -u
here=$(cd "$(dirname "$0")" && pwd)
man=$here/../firmware/devices.manifest
commit= tmpl="https://gitlab.com/kernel-firmware/linux-firmware/-/raw/@COMMIT@/amdgpu/@NAME@" dir= out=
usage() { echo "usage: gen-manifest.sh --commit SHA [--manifest FILE] [--url-template URL] [--from-dir DIR] [--out FILE]"; }
while [ $# -gt 0 ]; do
	case $1 in
	-h|--help) usage; exit 0 ;;
	--commit) shift; commit=${1:-} ;;
	--manifest) shift; man=${1:-} ;;
	--url-template) shift; tmpl=${1:-} ;;
	--from-dir) shift; dir=${1:-} ;;
	--out) shift; out=${1:-} ;;
	*) usage >&2; exit 2 ;;
	esac
	shift
done
printf '%s\n' "$commit" | grep -Eq '^[0-9a-f]{40}$' || { echo "gen-manifest: --commit must be a full 40 character commit id" >&2; exit 2; }
[ -r "$man" ] || { echo "gen-manifest: cannot read $man" >&2; exit 2; }
case $tmpl in https://*|file://*) ;; *) echo "gen-manifest: the url template must start with https:// or file://" >&2; exit 2 ;; esac
printf '%s\n' "${tmpl%%#*}" | grep -q '@COMMIT@' || { echo "gen-manifest: the url template needs @COMMIT@ in the part before any #, so the files fetched are the ones at the pinned revision" >&2; exit 2; }
printf '%s\n' "${tmpl%%#*}" | grep -q '@NAME@' || { echo "gen-manifest: the url template needs @NAME@" >&2; exit 2; }
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
t=$(mktemp -d "${TMPDIR:-/var/tmp}/gen-manifest.XXXXXX") || exit 1
trap 'rm -rf "${t:?}"' EXIT
: > "$t/lines"
while read -r kind set name rest; do
	case $kind in file|optional) ;; *) continue ;; esac
	printf '%s\n' "$name" | grep -Eq '^[a-z0-9_]+\.bin$' || { echo "gen-manifest: bad file name '$name'" >&2; exit 1; }
	f=$t/blob
	rm -f "$f"
	if [ -n "$dir" ]; then
		[ -f "$dir/$name" ] && cp "$dir/$name" "$f"
	else
		u=$(printf '%s\n' "$tmpl" | sed -e "s|@COMMIT@|$commit|g" -e "s|@NAME@|$name|g")
		fetch -q -T 60 -o "$f" "$u" 2>/dev/null
	fi
	if [ ! -s "$f" ]; then
		if [ "$kind" = optional ]; then echo "gen-manifest: optional $name not at $commit; left out" >&2; continue; fi
		echo "gen-manifest: required $name not available; nothing written" >&2; exit 1
	fi
	echo "$kind $set $name $(wc -c < "$f" | tr -d ' ') $(sha "$f")" >> "$t/lines"
done < "$man"
{
	awk -v r="$commit" -v tm="$tmpl" '
		$1=="file" || $1=="optional" || $1=="fwsource" { next }
		$1=="revision" { print "revision " r; print "fwsource commit " r; print "fwsource url " tm; next }
		{ print }' "$man"
	cat "$t/lines"
} > "$t/new"
if [ -n "$out" ]; then cp "$t/new" "$out"; else cat "$t/new"; fi
