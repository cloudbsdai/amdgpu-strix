#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
#
# kmod-symbols.sh - check that a FreeBSD kernel module's undefined symbols can
# all be resolved, and diff two modules' undefined-symbol sets.
#
# Part of the amdgpu Strix Point tooling.
#
# usage:
#   kmod-symbols.sh check <module.ko> <kernel-binary> <resolver-dir> [<resolver.ko> ...]
#   kmod-symbols.sh diff  <module-a.ko> <module-b.ko>
#
# "check" prints the undefined symbols of the module that no resolver can
# provide.  A module is loadable only when that list is empty.
#
# Resolvers, in the order the loader finds them:
#   - the kernel binary: its defined dynamic symbols (nm -D --defined-only)
#     are what kldsym(8) publishes to modules;
#   - the resolver directory: every module in it, whose exported symbols the
#     loader resolves between modules.  On FreeBSD CURRENT the LinuxKPI
#     compatibility layer is a module (linuxkpi.ko) and so are the pieces it
#     stands on (lindebugfs.ko for the debugfs entry points,
#     linuxkpi_hdmi.ko / linuxkpi_video.ko for the HDMI helpers), which is why
#     they are not in the kernel binary;
#   - __this_linker_file: a pseudo-symbol the loader resolves itself
#     (kern_linker.c, linker_file_lookup_symbol), used by LinuxKPI to
#     populate THIS_MODULE.  It has no definition in any binary.
#
# "diff" prints the symbols undefined in A but not in B, and the reverse.
#
# The tool fails closed.  If nm cannot read a file, or reads it but finds
# nothing usable, the tool exits 1 with a diagnostic: a module that could not
# be parsed is not a module that links cleanly.
#
# Exit status: 0 on success, 1 on a usage or tool error (including a file nm
# could not read), 2 when "check" finds an unresolved symbol.
#
# All rights reserved.

set -u

PROG=${0##*/}

die() {
	echo "$PROG: $*" >&2
	exit 1
}

usage() {
	sed -n '3,40p' "$0" | sed 's/^# \{0,1\}//'
	exit 1
}

[ $# -ge 1 ] || usage

cmd=$1
shift

# A private directory, so nothing else on the host can seed the files or
# redirect them.  mktemp -d makes it mode 0700 and owned by us.
if [ -n "${TMPDIR:-}" ] && [ ! -d "$TMPDIR" ]; then
	TMPDIR=/tmp
fi
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/kmodsym.XXXXXX") || exit 1
trap 'rm -rf "$tmpdir"' EXIT INT TERM

# nm the undefined symbols of a module into $tmpdir/<name>.undef.
# Fails closed: nm's own status is checked, its stderr is not discarded, and an
# empty parse is refused rather than read as "no undefined symbols".
undefined_of() {
	in=$1
	out=$2
	label=$3
	[ -f "$in" ] || die "no such file: $in"
	if ! nm -u "$in" > "$tmpdir/$out.raw" 2>"$tmpdir/$out.err"; then
		echo "$PROG: nm failed on $label ($in):" >&2
		sed 's/^/  /' "$tmpdir/$out.err" >&2
		exit 1
	fi
	if [ ! -s "$tmpdir/$out.raw" ]; then
		echo "$PROG: nm read no undefined symbols from $label ($in);" \
		    "not an ELF object, or the wrong toolchain" >&2
		exit 1
	fi
	awk 'NF >= 2 { print $NF }' "$tmpdir/$out.raw" | sort -u > "$tmpdir/$out"
}

# The defined dynamic symbols of the kernel: what it publishes to modules.
# --defined-only matters: an undefined entry in the dynamic table is a
# reference, not a definition, and must not satisfy a module's need.
defined_dynamic_of() {
	in=$1
	out=$2
	[ -f "$in" ] || die "no such file: $in"
	if ! nm -D --defined-only "$in" > "$tmpdir/$out.raw" 2>"$tmpdir/$out.err"; then
		echo "$PROG: nm failed on the kernel ($in):" >&2
		sed 's/^/  /' "$tmpdir/$out.err" >&2
		exit 1
	fi
	if [ ! -s "$tmpdir/$out.raw" ]; then
		echo "$PROG: nm read no defined symbols from the kernel ($in);" \
		    "not an ELF object, or the wrong toolchain" >&2
		exit 1
	fi
	awk 'NF >= 2 { print $NF }' "$tmpdir/$out.raw" | sort -u > "$tmpdir/$out"
}

case $cmd in
check)
	[ $# -ge 3 ] || usage
	mod=$1
	kernel=$2
	resdir=$3
	shift 3
	[ -d "$resdir" ] || die "no such resolver directory: $resdir"

	undefined_of "$mod" undef "the module"
	defined_dynamic_of "$kernel" kernel

	# What the resolver modules publish.
	: > "$tmpdir/mods"
	for s in "$resdir"/*.ko "$@"; do
		[ -f "$s" ] || continue
		nm -g "$s" 2>/dev/null \
			| awk 'NF >= 3 && $2 ~ /^[TDBRW]$/ { print $NF }' \
			| sort -u >> "$tmpdir/mods"
	done
	sort -u "$tmpdir/mods" -o "$tmpdir/mods"

	cat "$tmpdir/kernel" "$tmpdir/mods" | sort -u > "$tmpdir/known"

	# The loader resolves this one itself; no binary defines it.
	echo __this_linker_file >> "$tmpdir/known"
	sort -u "$tmpdir/known" -o "$tmpdir/known"

	unresolved=$(comm -23 "$tmpdir/undef" "$tmpdir/known")
	n=$(printf '%s\n' "$unresolved" | grep -c . )
	total=$(grep -c . < "$tmpdir/undef")

	echo "module: $mod"
	echo "undefined symbols: $total"
	echo "resolvable: $(( total - n ))"
	echo "unresolved: $n"
	if [ "$n" -gt 0 ]; then
		echo "$unresolved" | sed 's/^/  /'
	fi

	if [ "$n" -ne 0 ]; then
		exit 2
	fi
	exit 0
	;;
diff)
	[ $# -eq 2 ] || usage
	a=$1
	b=$2

	undefined_of "$a" a "the first module"
	undefined_of "$b" b "the second module"

	echo "only in $a:"
	comm -23 "$tmpdir/a" "$tmpdir/b" | sed 's/^/  /'
	echo "only in $b:"
	comm -13 "$tmpdir/a" "$tmpdir/b" | sed 's/^/  /'
	echo "in both: $(comm -12 "$tmpdir/a" "$tmpdir/b" | grep -c .)"
	;;
*)
	usage
	;;
esac
