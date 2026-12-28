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
# SHA-256 of the DER SubjectPublicKeyInfo of the shipped public key (documented in strix-amdgpu(8));
# when --pub is not given, firmware/prebuilt.pub must have exactly this fingerprint, so a swapped
# public key cannot make the self-verify circular
PINNED_FPR=510291ea874f22ed0cf01d91a8f45caa988a96cd16a4e59a8e9cea7859f726c3
PUBGIVEN=
die() { printf '%s\n' "sign-index: $1" >&2; [ -z "${2:-}" ] || printf '%s\n' "next: $2" >&2; exit "${3:-1}"; }
case ${1:-} in -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
while [ $# -gt 0 ]; do
	case $1 in
	--key) shift; case ${1:-} in ""|-*) die "--key needs a file" "" 2 ;; esac; KEY=$1 ;;
	--pub) shift; case ${1:-} in ""|-*) die "--pub needs a file" "" 2 ;; esac; PUB=$1; PUBGIVEN=1 ;;
	-*) die "unknown option $1" "see --help" 2 ;;
	*) break ;;
	esac
	shift
done
[ $# -eq 1 ] || die "give exactly one directory holding the index" "sign-index.sh DIR" 2
DIR=$1
command -v openssl >/dev/null 2>&1 || die "openssl is not installed" "pkg install openssl"
[ ! -L "$DIR" ] || die "$DIR is a symbolic link; refused" "name the real directory you publish"
[ -d "$DIR" ] || die "$DIR is not a directory" "give the directory you publish"
DIR=$(cd "$DIR" && pwd -P) || die "cannot enter $DIR" "check the directory"
[ -f "$DIR/index" ] && [ -s "$DIR/index" ] || die "$DIR/index is missing or empty" "write the index first"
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
if [ -z "$PUBGIVEN" ]; then
	_fp=$(openssl pkey -pubin -in "$PUB" -outform DER 2>/dev/null | openssl dgst -sha256 | awk '{print $NF}')
	[ "$_fp" = "$PINNED_FPR" ] || die "the public key $PUB has fingerprint ${_fp:-unreadable}, not the pinned $PINNED_FPR" "restore firmware/prebuilt.pub, or change the key on purpose in both this script and the documentation"
fi
# Everything below happens in a private directory (0700, made by mktemp) that is a sibling of the publish
# directory, not a child of it: somebody who can write the publish directory cannot reach it, and no path in the
# publish directory is ever opened for writing. The index is copied there once, and the copy is what is checked
# and signed; the signature is renamed into place, and what was published is verified again afterwards.
_parent=$(dirname "$DIR")
_pm=$(stat -f %Lp "$_parent" 2>/dev/null); _pu=$(stat -f %u "$_parent" 2>/dev/null)
_g=${_pm%?}; _g=${_g#"${_g%?}"}; _o=${_pm#"${_pm%?}"}
_sticky=0; if [ ${#_pm} -ge 4 ]; then case ${_pm%???} in 1|3|5|7) _sticky=1 ;; esac; fi
case $_g$_o in
*[2367]*) [ $_sticky = 1 ] || die "the parent $_parent of the publish directory is writable by others (mode $_pm); the private work directory would not be private" "chmod go-w $_parent, or publish from a directory whose parent only root can write" ;;
esac
[ "$_pu" = "$_owner" ] || [ "$_pu" = 0 ] || die "the parent $_parent of the publish directory is owned by uid $_pu, not root" "publish from a directory whose parent root owns"
_old=$(umask); umask 077
_wd=$(mktemp -d "$_parent/.sign-index.XXXXXX") || { umask "$_old"; die "cannot create a private work directory beside $DIR" "check that root can write $_parent"; }
umask "$_old"
trap 'rm -rf "$_wd"' EXIT HUP INT TERM
[ "$(stat -f %d "$_wd")" = "$(stat -f %d "$DIR")" ] || die "the work directory and $DIR are on different file systems, so the signature could not be renamed into place" "publish from a directory on the same file system as its parent"
cp "$DIR/index" "$_wd/index" || die "cannot read $DIR/index" "check the file"
_isz=$(wc -c < "$_wd/index" | tr -d ' ')
[ "$_isz" -le "$MAX_INDEX" ] || die "$DIR/index is $_isz bytes; the package reads at most $MAX_INDEX and would ignore it" "publish fewer kernels per index"
# the index must have the shape the package parses: module ARCH K IDENT SIZE SHA256 FILE [linker=lld21] per line
_bad=$(awk '/^[ \t]*(#|$)/ { next } !($1 == "module" && (NF == 7 || (NF == 8 && $8 == "linker=lld21")) && $5 ~ /^[0-9]+$/ && $6 ~ /^[0-9a-f]{64}$/ && $7 ~ /^[A-Za-z0-9._+-]+$/) { print NR; exit }' "$_wd/index")
[ -z "$_bad" ] || die "line $_bad of $DIR/index is not 'module ARCH K IDENT SIZE SHA256 FILE [linker=lld21]'" "fix the index; the package would refuse or ignore it"
# what is already at the target: a link or a directory is refused, never written through or into
[ ! -L "$DIR/index.sig" ] || die "$DIR/index.sig is a symbolic link; refused" "remove it and run again"
[ ! -d "$DIR/index.sig" ] || die "$DIR/index.sig is a directory; refused" "remove it and run again"
[ ! -e "$DIR/index.sig.new" ] && [ ! -L "$DIR/index.sig.new" ] || die "$DIR/index.sig.new already exists; refused" "remove it and run again"
openssl dgst -sha256 -sign "$KEY" -out "$_wd/index.sig" "$_wd/index" 2>/dev/null || die "openssl could not sign with $KEY" "check that the file is a private key"
openssl dgst -sha256 -verify "$PUB" -signature "$_wd/index.sig" "$_wd/index" >/dev/null 2>&1 || die "the signature does not verify against $PUB: the signing key is not the one the package ships" "sign with the matching key, or replace firmware/prebuilt.pub and rebuild the package"
chmod 644 "$_wd/index.sig"
# hand the artifact back to whoever owns the publish directory (doas runs this as root); -h: never follow a link
chown -h "$(stat -f %u "$DIR")" "$_wd/index.sig" 2>/dev/null
# rename(2) over the target: it replaces a link instead of following it (a directory was refused above)
mv -f "$_wd/index.sig" "$DIR/index.sig" || die "cannot write $DIR/index.sig" "check the directory"
# what is published now must be one regular file that verifies the index that is published now
if [ -L "$DIR/index.sig" ] || [ ! -f "$DIR/index.sig" ]; then die "$DIR/index.sig is not a regular file after the rename; nothing was published" "remove whatever is at that name and run again"; fi
openssl dgst -sha256 -verify "$PUB" -signature "$DIR/index.sig" "$DIR/index" >/dev/null 2>&1 || { rm -f "$DIR/index.sig"; die "$DIR/index.sig does not verify $DIR/index after the rename (the index changed while it was signed); the signature was removed" "run again with a stable publish directory"; }
printf '%s\n' "sign-index: signed $DIR/index; $DIR/index.sig verifies against $PUB"
