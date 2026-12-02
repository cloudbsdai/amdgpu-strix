#!/bin/sh
# sign-index.sh - the publish step for the prebuilt module index: sign DIR/index into DIR/index.sig
# with the Strix signing key, then verify the result against the public key the package ships
# (firmware/prebuilt.pub), so a wrong or stale key is caught before anything is published.
# The private key lives in a root-only store outside every repository; this script reads it
# in place, never copies it, and never prints it. Run it through doas:
#   doas sh tools/sign-index.sh DIR        (make sign-index INDEX_DIR=DIR does exactly that)
# usage: sign-index.sh [--key FILE] [--pub FILE] DIR
# Exit: 0 signed and verified, 1 failure, 2 usage.
# SPDX-License-Identifier: BSD-2-Clause
here=$(cd "$(dirname "$0")" && pwd)
KEY=${STRIX_SIGN_KEY:-/root/.config/strix-sign/prebuilt.key}
PUB=$here/../firmware/prebuilt.pub
die() { printf '%s\n' "sign-index: $1" >&2; [ -z "${2:-}" ] || printf '%s\n' "next: $2" >&2; exit "${3:-1}"; }
case ${1:-} in -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
while [ $# -gt 0 ]; do
	case $1 in
	--key) shift; [ -n "${1:-}" ] || die "--key needs a file" "" 2; KEY=$1 ;;
	--pub) shift; [ -n "${1:-}" ] || die "--pub needs a file" "" 2; PUB=$1 ;;
	-*) die "unknown option $1" "see --help" 2 ;;
	*) break ;;
	esac
	shift
done
[ $# -eq 1 ] || die "give exactly one directory holding the index" "sign-index.sh DIR" 2
DIR=$1
command -v openssl >/dev/null 2>&1 || die "openssl is not installed" "pkg install openssl"
[ -d "$DIR" ] || die "$DIR is not a directory" "give the directory you publish"
[ -f "$DIR/index" ] && [ -s "$DIR/index" ] || die "$DIR/index is missing or empty" "write the index first"
[ -f "$KEY" ] && [ ! -L "$KEY" ] || die "the signing key $KEY does not exist" "run this through doas, on the host that holds the key (STRIX_SIGN_KEY names another file)"
_perm=$(stat -f %Lp "$KEY" 2>/dev/null) || die "cannot stat $KEY" "check the file"
case $_perm in
600|400) ;;
*) die "the signing key $KEY has mode $_perm; it must be 600 or 400" "chmod 600 $KEY" ;;
esac
[ -r "$KEY" ] || die "cannot read $KEY" "run this through doas"
[ -f "$PUB" ] || die "the public key $PUB is missing" "the package ships firmware/prebuilt.pub"
_tmp="$DIR/.index.sig.$$"
trap 'rm -f "$_tmp"' EXIT HUP INT TERM
openssl dgst -sha256 -sign "$KEY" -out "$_tmp" "$DIR/index" 2>/dev/null || die "openssl could not sign with $KEY" "check that the file is a private key"
openssl dgst -sha256 -verify "$PUB" -signature "$_tmp" "$DIR/index" >/dev/null 2>&1 || die "the signature does not verify against $PUB: the signing key is not the one the package ships" "sign with the matching key, or replace firmware/prebuilt.pub and rebuild the package"
mv -f "$_tmp" "$DIR/index.sig" || die "cannot write $DIR/index.sig" "check the directory"
[ -z "${DOAS_USER:-}" ] || chown "$DOAS_USER" "$DIR/index.sig" 2>/dev/null
printf '%s\n' "sign-index: signed $DIR/index; $DIR/index.sig verifies against $PUB"
