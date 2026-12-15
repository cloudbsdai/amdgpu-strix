#!/bin/sh
# test-kmod-deps.sh: the module dependency records of the four modules against the load order.
# The fixture tests/fixtures/kldxref-modules.txt is the verbatim output of `kldxref -d -v` run on
# the four built modules (amdgpu.ko dmabuf.ko drm.ko ttm.ko, arm64 kernel 1600030). From it the
# test takes what each module provides (module NAME, interface NAME.VERSION) and what it requires
# (depends on NAME.VERSION (MIN,MAX)), and checks the load order the load command uses: every
# requirement a module of the set can satisfy is satisfied at the required version by a module
# that loads earlier. Static: nothing is loaded and no module is read. Not for root.
# SPDX-License-Identifier: BSD-2-Clause
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
FX=$SRC/tests/fixtures/kldxref-modules.txt
PASS=0 FAILN=0
t() { _d=$1; shift; if "$@"; then PASS=$((PASS + 1)); else FAILN=$((FAILN + 1)); echo "FAIL: $_d"; fi; }

# provides DUMP: "MODULE PROVIDED-NAME VERSION" per interface a module of the set provides
provides() { awk '/^[^ ]/ { m = $1; sub(/\.ko$/, "", m) } $1 == "interface" { n = $2; v = n; sub(/\.[0-9]+$/, "", n); sub(/^.*\./, "", v); print m, n, v }' "$1"; }
# requires DUMP: "MODULE REQUIRED-NAME MIN MAX" per dependency
requires() { awk '/^[^ ]/ { m = $1; sub(/\.ko$/, "", m) } $1 == "depends" { n = $3; sub(/\.[0-9]+$/, "", n); lo = $4; gsub(/[(),]/, " ", lo); split(lo, r, " "); print m, n, r[1], r[2] }' "$1"; }

# inset_count DUMP: how many requirements name something a module of the set provides
inset_count() { _names=$(provides "$1" | awk '{ printf " %s ", $2 }'); requires "$1" | awk -v list="$_names" 'index(list, " " $2 " ") { c++ } END { print c + 0 }'; }

# order_ok DUMP ORDER...: each requirement a module of the set provides is met by an earlier module
order_ok() {
	_dump=$1; shift
	[ "$(inset_count "$_dump")" -gt 0 ] || { echo "no requirement of the set was checked" >&2; return 1; }
	_p=$(provides "$_dump"); _r=$(requires "$_dump")
	printf '%s\n' "$_r" | while read -r _m _n _lo _hi; do
		_prov=$(printf '%s\n' "$_p" | awk -v n="$_n" '$2 == n { print $1, $3 }')
		[ -n "$_prov" ] || continue                       # not ours: the kernel or a base module provides it
		_pm=${_prov% *}; _pv=${_prov#* }
		[ "$_pv" -ge "$_lo" ] && [ "$_pv" -le "$_hi" ] || { echo "version: $_m needs $_n $_lo-$_hi, $_pm provides $_pv" >&2; exit 1; }
		_seen=; for _x in "$@"; do [ "$_x" = "$_m" ] && break; [ "$_x" = "$_pm" ] && _seen=1; done
		[ -n "$_seen" ] || { echo "order: $_m needs $_n from $_pm, which does not load first" >&2; exit 1; }
	done
}

# the load order the load command uses: the real kld provider, with the state it reads stubbed;
# one module per line, and the provider's own exit status
kld_order_now() {
	( st_get() { echo "amdgpu dmabuf ttm drm"; }
	  . "$SRC/tools/providers/kld.real.sh" && kld_order )
}

echo "== kmod dependency records"
t "the fixture exists" test -s "$FX"
t "the set provides dmabuf, drmn and ttm" test "$(provides "$FX" | awk '{ print $2 }' | sort | tr '\n' ' ')" = "dmabuf drmn ttm "
t "drm.ko provides drmn at version 2" test "$(provides "$FX" | awk '$2 == "drmn" { print $1, $3 }')" = "drm 2"
t "ttm requires drmn at version 2 exactly" test "$(requires "$FX" | awk '$1 == "ttm" && $2 == "drmn" { print $3, $4 }')" = "2 2"
ORDER=$(kld_order_now) || { echo "FAIL: the load order could not be read"; exit 1; }
set --
while read -r _m; do set -- "$@" "$_m"; done <<EOT
$ORDER
EOT
t "the load order puts every provider before the module that requires it" order_ok "$FX" "$@"
t "the load order loads the four modules, once each" test "$(printf '%s\n' "$@" | sort | tr '\n' ' ')" = "amdgpu dmabuf drm ttm "

echo "== the check fails when it should"
MUT=$(mktemp -d "${TMPDIR:-/var/tmp}/kmod-deps.XXXXXX") || exit 2; trap 'rm -rf "$MUT"' EXIT
sed 's/interface drmn.2/interface drmn.3/' "$FX" > "$MUT/v3.txt"
refuses() { ! "$@" 2>/dev/null; }
t "the order of boot C (dmabuf ttm drm amdgpu) is refused" refuses order_ok "$FX" dmabuf ttm drm amdgpu
t "drm after amdgpu is refused" refuses order_ok "$FX" dmabuf ttm amdgpu drm
t "amdgpu before drm alone is refused (amdgpu requires drmn)" refuses order_ok "$FX" dmabuf amdgpu drm ttm
t "drm before dmabuf alone is refused (drm requires dmabuf)" refuses order_ok "$FX" drm dmabuf ttm amdgpu
t "a provider at another version is refused" refuses order_ok "$MUT/v3.txt" dmabuf drm ttm amdgpu
printf 'dmabuf.ko\n  interface dmabuf.1\n' > "$MUT/nodeps.txt"
t "a dump with no requirement of the set is refused, not passed" refuses order_ok "$MUT/nodeps.txt" dmabuf
t "the fixture holds six requirements of the set" test "$(inset_count "$FX")" = 6

echo "passed $PASS, failed $FAILN"
[ "$FAILN" -eq 0 ]
