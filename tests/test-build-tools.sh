#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# test-build-tools.sh - positive and negative tests for kmod-symbols.sh, strix-objects.sh and summarize-build-log.sh.
# Positive cases feed each tool good input and require success; negative
# cases drive it into an error and require the documented status.
# usage: test-build-tools.sh      (needs cc and nm; scratch under the repo's tmp/
# unless TMPDIR is set)
set -u
here=$(cd "$(dirname "$0")/../tools" && pwd)
: "${TMPDIR:=$here/../tmp}"
mkdir -p "$TMPDIR" || exit 1
export TMPDIR
d=$(mktemp -d "$TMPDIR/tooltest.XXXXXX") || exit 1
trap 'rm -rf "$d"' EXIT
fail=0
expect() { # name want-status cmd...
	n=$1; w=$2; shift 2
	"$@" >/dev/null 2>&1; r=$?
	if [ "$r" -eq "$w" ]; then echo "ok   $n"; else echo "FAIL $n (got $r, want $w)"; fail=1; fi
}
printf 'cc -c foo.c\n' > "$d/nomarker.log"
printf 'cc -c foo.c\nALL_EXIT=1\n' > "$d/failed.log"
printf 'ALL_EXIT=0\n' > "$d/good.log"
printf 'ALL_EXIT=\n' > "$d/emptystatus.log"
expect summarize-no-args 1 sh "$here/summarize-build-log.sh"
expect summarize-missing-log 1 sh "$here/summarize-build-log.sh" "$d/absent.log"
expect summarize-no-exit-marker 1 sh "$here/summarize-build-log.sh" "$d/nomarker.log"
expect summarize-failed-build 2 sh "$here/summarize-build-log.sh" "$d/failed.log"
expect summarize-good 0 sh "$here/summarize-build-log.sh" "$d/good.log"
expect summarize-empty-status 1 sh "$here/summarize-build-log.sh" "$d/emptystatus.log"
: > "$d/empty.ko"
expect objects-no-args 1 sh "$here/strix-objects.sh"
expect objects-missing-module 1 sh "$here/strix-objects.sh" "$d/absent.ko"
expect objects-empty-module-not-ok 0 sh -c '! sh "$0" "$1"' "$here/strix-objects.sh" "$d/empty.ko"
expect symbols-no-args 1 sh "$here/kmod-symbols.sh"
expect symbols-missing-module 1 sh "$here/kmod-symbols.sh" check "$d/absent.ko"

# Positive cases: fake modules built from C, with the symbols the tools want.
strix_syms='soc21_common_ip_block gfxhub_v11_5_0_funcs mes_v11_0_funcs
	sdma_reg_list_6_0 psp_v13_0_funcs smu_v14_0_0_ppt_funcs
	vcn_reg_list_4_0_5 vpe_v6_1_funcs dcn35_funcs dcn351_funcs
	amdgpu_atcs_call amdgpu_atif_call'
: > "$d/strix.c"
for s in $strix_syms; do echo "int $s = 1;" >> "$d/strix.c"; done
cc -c -o "$d/strix.ko" "$d/strix.c" || { echo "FAIL cc strix.c"; exit 1; }
grep -v vpe_v6_1_funcs "$d/strix.c" > "$d/novpe.c"
cc -c -o "$d/novpe.ko" "$d/novpe.c" || { echo "FAIL cc novpe.c"; exit 1; }
expect objects-all-present 0 sh "$here/strix-objects.sh" "$d/strix.ko"
expect objects-one-missing 2 sh "$here/strix-objects.sh" "$d/novpe.ko"

# kmod-symbols: a module needing kern_sym (kernel) and lkpi_sym (resolver).
printf 'int kern_sym(void) { return 0; }\n' > "$d/kern.c"
cc -shared -fPIC -o "$d/kernel" "$d/kern.c" || { echo "FAIL cc kern.c"; exit 1; }
mkdir "$d/res"
printf 'int lkpi_sym(void) { return 0; }\n' > "$d/lkpi.c"
cc -c -o "$d/res/linuxkpi.ko" "$d/lkpi.c" || { echo "FAIL cc lkpi.c"; exit 1; }
printf 'int kern_sym(void); int lkpi_sym(void);\nint f(void) { return kern_sym() + lkpi_sym(); }\n' > "$d/mod.c"
cc -c -o "$d/mod.ko" "$d/mod.c" || { echo "FAIL cc mod.c"; exit 1; }
printf 'int kern_sym(void); int other_sym(void);\nint g(void) { return kern_sym() + other_sym(); }\n' > "$d/bad.c"
cc -c -o "$d/bad.ko" "$d/bad.c" || { echo "FAIL cc bad.c"; exit 1; }
expect symbols-check-resolved 0 sh "$here/kmod-symbols.sh" check "$d/mod.ko" "$d/kernel" "$d/res"
expect symbols-check-unresolved 2 sh "$here/kmod-symbols.sh" check "$d/bad.ko" "$d/kernel" "$d/res"
expect symbols-diff 0 sh "$here/kmod-symbols.sh" diff "$d/mod.ko" "$d/bad.ko"
expect symbols-diff-lists-other 0 sh -c 'sh "$0" diff "$1" "$2" | grep -q other_sym' "$here/kmod-symbols.sh" "$d/mod.ko" "$d/bad.ko"
# strix-objects.sh must leave nothing behind in TMPDIR.
mkdir "$d/leak"
TMPDIR="$d/leak" sh "$here/strix-objects.sh" "$d/strix.ko" >/dev/null 2>&1
TMPDIR="$d/leak" sh "$here/strix-objects.sh" "$d/empty.ko" >/dev/null 2>&1
expect objects-no-temp-leak 0 sh -c '[ -z "$(ls -A "$0")" ]' "$d/leak"
exit $fail
