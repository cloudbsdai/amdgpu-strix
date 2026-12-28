#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
#
# strix-objects.sh - check that a built drm-kmod module really contains the
# Strix Point IP blocks.
#
# Part of the amdgpu Strix Point tooling.
#
# usage:
#   strix-objects.sh <amdgpu.ko>
#
# The check reads the symbol table of the LINKED module.  That is deliberate:
# a check that only looks for object file names in an object tree can be
# satisfied by objects left behind by an earlier build, and it cannot show
# that the code was linked into the module at all.  A symbol that the module
# defines is proof that the code is in the module.
#
# One symbol per IP block, chosen to be defined only by that block:
#
#   soc21_common_ip_block      the soc21 common block (GC 11.5.0/1/2)
#   gfxhub_v11_5_0_funcs       GC 11.5.0
#   mes_v11_0_funcs            MES 11.5
#   sdma_reg_list_6_0          SDMA 6.1
#   psp_v13_0_funcs            PSP 14.0.0, on the v13_0 implementation
#   smu_v14_0_0_ppt_funcs      SMU 14.0.0
#   vcn_reg_list_4_0_5         VCN 4.0.5
#   vpe_v6_1_funcs             VPE 6.1
#   dcn35_funcs                DCN 3.5 display core
#   dcn351_funcs               DCN 3.5.1 display core
#   amdgpu_atcs_call           the ACPI ATCS glue (APU only)
#   amdgpu_atif_call           the ACPI ATIF glue (APU only)
#
# Exit status: 0 when every symbol is present, 1 on a usage or tool error
# (including a module nm cannot read), 2 when a symbol is missing.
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

[ $# -eq 1 ] || usage

mod=$1
[ -f "$mod" ] || die "no such module: $mod"

tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/strixobj.XXXXXX") || exit 1
trap 'rm -rf "$tmpdir"' EXIT INT TERM

if ! nm "$mod" > "$tmpdir"/syms 2>"$tmpdir"/err; then
	echo "$PROG: nm failed on $mod:" >&2
	sed 's/^/  /' "$tmpdir"/err >&2
	exit 1
fi
if [ ! -s "$tmpdir"/syms ]; then
	echo "$PROG: nm read no symbols from $mod; not an ELF object, or the" \
	    "wrong toolchain" >&2
	exit 1
fi
awk '{ print $NF }' "$tmpdir"/syms | sort -u > "$tmpdir"/names

missing=0
for sym in soc21_common_ip_block gfxhub_v11_5_0_funcs mes_v11_0_funcs \
	sdma_reg_list_6_0 psp_v13_0_funcs smu_v14_0_0_ppt_funcs \
	vcn_reg_list_4_0_5 vpe_v6_1_funcs dcn35_funcs dcn351_funcs \
	amdgpu_atcs_call amdgpu_atif_call; do
	if grep -qx "$sym" "$tmpdir"/names; then
		printf 'present  %s\n' "$sym"
	else
		printf 'MISSING  %s\n' "$sym"
		missing=$(( missing + 1 ))
	fi
done

if [ "$missing" -gt 0 ]; then
	echo "$PROG: $missing symbol(s) missing from $mod" >&2
	exit 2
fi

echo "all required symbols present in $mod"
exit 0
