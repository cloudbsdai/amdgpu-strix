#!/bin/sh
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

# check_guard NAME FILE CALL: exactly one DC_FP_START and one DC_FP_END, the call line
# directly after the first and directly before the second.
check_guard() {
	awk -v call="$3" '
		/DC_FP_START\(\);/ { ns++; s = NR }
		/DC_FP_END\(\);/ { ne++; e = NR }
		/^[ \t]*[a-z_]+\(/ && index($0, call) { c = NR }
		END { exit !(ns == 1 && ne == 1 && c == s + 1 && e == c + 1) }' "$2" && ok "$1 guards $3" || bad "$1 does not guard $3 exactly once"
}

# patch_case PATCH CALL: the fixture site, before and after applying PATCH.
patch_case() {
	p=$root/overlay/patches/$1
	[ -f "$p" ] || { bad "$1 exists"; return; }
	target=$(sed -n 's/^+++ \([^ 	]*\).*/\1/p' "$p" | head -1)
	w=$d/$1; mkdir -p "$w/$(dirname "$target")"
	cp "$here/fixtures/dcfp/dml-init-site.txt" "$w/$target"
	if grep -q 'DC_FP_START' "$w/$target"; then bad "$1 fixture already guarded"; else ok "$1 fixture is unguarded"; fi
	if (cd "$w" && patch -s -p0 < "$p") >/dev/null 2>&1; then ok "$1 applies"; else bad "$1 applies"; return; fi
	check_guard "$1" "$w/$target" "$2"
	if [ -n "${STRIX_DRM_TREE:-}" ]; then
		if (cd "$STRIX_DRM_TREE" && patch -s --dry-run -p0 < "$p") >/dev/null 2>&1; then ok "$1 applies to $STRIX_DRM_TREE"; else bad "$1 applies to $STRIX_DRM_TREE"; fi
	else
		echo "skip $1 real-tree dry run (set STRIX_DRM_TREE to an unpatched drm-kmod tree)"
	fi
	grep -qxF "$1 0 all" "$root/overlay/series" && ok "$1 is in the series for every architecture" || bad "$1 is not in the series for every architecture"
}

patch_case patch-dcn35-dml-init-fp.diff dml_init_instance
[ $fail -eq 0 ] && echo "dcfp patch tests passed" || echo "dcfp patch tests failed"
exit $fail
