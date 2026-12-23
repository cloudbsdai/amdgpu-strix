#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# test-dcfp-patches.sh - the DC_FP overlay patches: each patch is in the series for every
# architecture, applies to the source lines it names, and puts the floating-point call
# between DC_FP_START() and DC_FP_END(). The source excerpt is a fixture, not the tree.
# usage: test-dcfp-patches.sh   (scratch under TMPDIR)
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$here/..
: "${TMPDIR:=$root/tmp}"
mkdir -p "$TMPDIR" || exit 1
d=$(mktemp -d "$TMPDIR/dcfppatch.XXXXXX") || exit 1
trap 'rm -rf "$d"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# between FILE CALL: exactly one DC_FP_START and one DC_FP_END, with the call line between them.
between() {
	awk -v call="$2" '
		/DC_FP_START\(\);/ { ns++; s = NR }
		/DC_FP_END\(\);/ { ne++; e = NR }
		/^[ \t]*[a-z_0-9]+\(/ && index($0, call) { c = NR }
		END { exit !(ns == 1 && ne == 1 && s < c && c < e) }' "$1"
}

# patch_case PATCH CALL FIXTURE: the fixture site, before and after applying PATCH.
patch_case() {
	p=$root/overlay/patches/$1
	[ -f "$p" ] || { bad "$1 exists"; return; }
	target=$(sed -n 's/^+++ \([^ 	]*\).*/\1/p' "$p" | head -1)
	w=$d/$1; mkdir -p "$w/$(dirname "$target")"
	cp "$here/fixtures/dcfp/$3" "$w/$target"
	if between "$w/$target" "$2"; then bad "$1 fixture already guarded"; else ok "$1 fixture is unguarded"; fi
	if (cd "$w" && patch -s -p0 < "$p") >/dev/null 2>&1; then ok "$1 applies"; else bad "$1 applies"; return; fi
	if between "$w/$target" "$2"; then ok "$1 guards $2"; else bad "$1 does not guard $2 exactly once"; fi
	if [ -n "${STRIX_DRM_TREE:-}" ]; then
		if (cd "$STRIX_DRM_TREE" && patch -s --dry-run -p0 < "$p") >/dev/null 2>&1; then ok "$1 applies to $STRIX_DRM_TREE"; else bad "$1 applies to $STRIX_DRM_TREE"; fi
	else
		echo "skip $1 real-tree dry run (set STRIX_DRM_TREE to an unpatched drm-kmod tree)"
	fi
	grep -qxF "$1 0 all" "$root/overlay/series" && ok "$1 is in the series for every architecture" || bad "$1 is not in the series for every architecture"
}

patch_case patch-dcn35-dml-init-fp.diff dml_init_instance dml-init-site.txt
patch_case patch-dcn351-dml-init-fp.diff dml_init_instance dml-init-site.txt
patch_case patch-dcn32-patch-dpm-table-fp.diff dcn32_patch_dpm_table dcn32-dpm-site.txt
[ $fail -eq 0 ] && echo "dcfp patch tests passed" || echo "dcfp patch tests failed"
exit $fail
