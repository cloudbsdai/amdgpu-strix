#!/bin/sh
# sign-index.sh - the publish step for the prebuilt module index: sign DIR/index into DIR/index.sig
# with the Strix signing key, then verify the result against the shipped public key
# (firmware/prebuilt.pub), so a wrong or stale key is caught before anything is published.
# The private key lives in a root-only store outside every repository; this script reads it
# in place, never copies it, and never prints it. It refuses a key that is not owned by root
# or not mode 600 or 400, and an index larger than the consumer reads. Run it through doas:
#   doas sh tools/sign-index.sh DIR        (make sign-index INDEX_DIR=DIR does exactly that)
# usage: sign-index.sh [--key FILE] [--pub FILE] DIR      (--key and --pub are for tests only)
# Exit: 0 signed and verified, 1 failure, 2 usage.
# SPDX-License-Identifier: BSD-2-Clause
here=$(cd "$(dirname "$0")" && pwd)
KEY=${STRIX_SIGN_KEY:-/root/.config/strix-sign/prebuilt.key}
PUB=$here/../firmware/prebuilt.pub
# the consumer (tools/providers/kmod.build.sh, kb_index) reads at most this many bytes of the index
MAX_INDEX=65536
die() { printf '%s\n' "sign-index: $1" >&2; [ -z "${2:-}" ] || printf '%s\n' "next: $2" >&2; exit "${3:-1}"; }
case ${1:-} in -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
while [ $# -gt 0 ]; do
	case $1 in
	--key) shift; case ${1:-} in ""|-*) die "--key needs a file" "" 2 ;; esac; KEY=$1 ;;
	--pub) shift; case ${1:-} in ""|-*) die "--pub needs a file" "" 2 ;; esac; PUB=$1 ;;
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
_isz=$(wc -c < "$DIR/index" | tr -d ' ')
[ "$_isz" -le "$MAX_INDEX" ] || die "$DIR/index is $_isz bytes; the package reads at most $MAX_INDEX and would ignore it" "publish fewer kernels per index"
[ -f "$KEY" ] && [ ! -L "$KEY" ] || die "the signing key $KEY does not exist" "run this through doas, on the host that holds the key (STRIX_SIGN_KEY names another file)"
# the key must belong to root; only the test harness run by a normal user may name that user instead
# (such a user cannot sign for anything but a scratch key of their own)
_owner=0
[ "${STRIX_TEST_HARNESS:-}" = 1 ] && [ "$(id -u)" != 0 ] && _owner=$(id -u)
[ "$(stat -f %u "$KEY" 2>/dev/null)" = "$_owner" ] || die "the signing key $KEY is not owned by root" "keep the key in the root-only store (/root/.config/strix-sign/, mode 0700) and chown it to root"
_perm=$(stat -f %Lp "$KEY" 2>/dev/null) || die "cannot stat $KEY" "check the file"
case $_perm in
600|400) ;;
*) die "the signing key $KEY has mode $_perm; it must be 600 or 400" "chmod 600 $KEY" ;;
esac
[ -r "$KEY" ] || die "cannot read $KEY" "run this through doas"
[ -f "$PUB" ] || die "the public key $PUB is missing" "the package ships firmware/prebuilt.pub"
# the temporary signature lives in a private directory (0700), never at a name an attacker can guess
_old=$(umask); umask 077
_wd=$(mktemp -d "${TMPDIR:-/tmp}/sign-index.XXXXXX") || { umask "$_old"; die "cannot create a private work directory" "set TMPDIR to a writable directory"; }
umask "$_old"
trap 'rm -rf "$_wd"' EXIT HUP INT TERM
_tmp="$_wd/index.sig"
openssl dgst -sha256 -sign "$KEY" -out "$_tmp" "$DIR/index" 2>/dev/null || die "openssl could not sign with $KEY" "check that the file is a private key"
openssl dgst -sha256 -verify "$PUB" -signature "$_tmp" "$DIR/index" >/dev/null 2>&1 || die "the signature does not verify against $PUB: the signing key is not the one the package ships" "sign with the matching key, or replace firmware/prebuilt.pub and rebuild the package"
cp "$_tmp" "$DIR/index.sig.new" || die "cannot write into $DIR" "check the directory"
# re-verify the bytes that will be published, then move them into place
openssl dgst -sha256 -verify "$PUB" -signature "$DIR/index.sig.new" "$DIR/index" >/dev/null 2>&1 || { rm -f "$DIR/index.sig.new"; die "the copied signature does not verify" "run again"; }
mv -f "$DIR/index.sig.new" "$DIR/index.sig" || die "cannot write $DIR/index.sig" "check the directory"
# hand the artifact back to whoever owns the publish directory (doas runs this as root)
chown "$(stat -f %u "$DIR")" "$DIR/index.sig" 2>/dev/null
printf '%s\n' "sign-index: signed $DIR/index; $DIR/index.sig verifies against $PUB"
