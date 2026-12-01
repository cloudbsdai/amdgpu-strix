#!/bin/sh
# Tests for strix-delta-scan.sh and fetch-scope-commits.sh, including the
# error paths. Uses a fake gh; touches nothing outside its own scratch dir.
# SPDX-License-Identifier: BSD-2-Clause
set -u
# Scratch: mktemp -d honours $TMPDIR; set TMPDIR to a work area to keep it off the system temp dir.
here=$(cd "$(dirname "$0")/../tools" && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT INT TERM
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
R=drivers/gpu/drm/amd
for t in a b; do mkdir -p "$W/$t/$R/amdgpu" "$W/$t/$R/pm"; done
printf 'x\n' > "$W/a/$R/amdgpu/same.c"; cp "$W/a/$R/amdgpu/same.c" "$W/b/$R/amdgpu/"
printf 'x\ny\n' > "$W/a/$R/amdgpu/diff.c"; printf 'x\nz\nw\n' > "$W/b/$R/amdgpu/diff.c"
printf 'o\n' > "$W/a/$R/amdgpu/onlya.c"; printf 'o\n' > "$W/b/$R/amdgpu/onlyb.c"
printf 'q\n' > "$W/a/$R/pm/excl.c"; printf 'r\n' > "$W/b/$R/pm/excl.c"
printf 'amdgpu/same.c\namdgpu/diff.c\namdgpu/onlya.c\namdgpu/onlyb.c\npm/excl.c\n-pm/excl.c\n' > "$W/m"

out=$(sh "$here/strix-delta-scan.sh" "$W/a" "$W/b" "$W/m" 2>&1); rc=$?
[ $rc -eq 0 ] && ok scan-rc || bad "scan-rc $rc"
echo "$out" | grep -q "^3 $R/amdgpu/diff.c\$" && ok scan-diff-count || bad "scan-diff-count: $out"
echo "$out" | grep -q "ONLY-A $R/amdgpu/onlya.c" && ok scan-only-a || bad scan-only-a
echo "$out" | grep -q "ONLY-B $R/amdgpu/onlyb.c" && ok scan-only-b || bad scan-only-b
echo "$out" | grep -q 'same.c' && bad scan-identical-listed || ok scan-identical-skipped
echo "$out" | grep -q 'excl.c' && bad scan-exclusion || ok scan-exclusion

# negative: usage, missing manifest, tree without the root
sh "$here/strix-delta-scan.sh" "$W/a" >/dev/null 2>&1; [ $? -eq 2 ] && ok scan-usage || bad scan-usage
sh "$here/strix-delta-scan.sh" "$W/a" "$W/b" "$W/nope" >/dev/null 2>&1; [ $? -eq 2 ] && ok scan-no-manifest || bad scan-no-manifest
mkdir "$W/empty"; sh "$here/strix-delta-scan.sh" "$W/a" "$W/empty" "$W/m" >/dev/null 2>&1; [ $? -eq 2 ] && ok scan-bad-tree || bad scan-bad-tree

# fetch: fake gh
mkdir "$W/bin"
cat > "$W/bin/gh" <<'G'
#!/bin/sh
[ -n "${FAKE_GH_FAIL:-}" ] && { echo "rate limit" >&2; exit 1; }
echo "$*" >> "${FAKE_GH_LOG:-/dev/null}"
echo "aaaaaaaaaaaa 2025-04-01 Fix the thing now"
G
chmod +x "$W/bin/gh"
sh_f() { PATH="$W/bin:$PATH" sh "$here/fetch-scope-commits.sh" "$@"; }
printf 'amdgpu/gfx_v11_0.c\npm/amdgpu_pm.c\n' > "$W/here.manifest"
printf 'pm/swsmu/smu14/*\n' > "$W/dir.manifest"
# fetch uses the manifest next to the script; run a copy so the test manifest applies
mkdir "$W/t"; cp "$here/fetch-scope-commits.sh" "$W/t/"; cp "$W/here.manifest" "$W/t/scope.manifest"
o=$(PATH="$W/bin:$PATH" sh "$W/t/fetch-scope-commits.sh" 2025-01-01T00:00:00Z 2025-12-01T00:00:00Z 2>&1); rc=$?
[ $rc -eq 0 ] && ok fetch-rc || bad "fetch-rc $rc"
[ "$o" = "aaaaaaaaaaaa 2025-04-01 drivers/gpu/drm/amd/amdgpu/gfx_v11_0.c,drivers/gpu/drm/amd/pm/amdgpu_pm.c Fix the thing now" ] && ok fetch-merge-and-subject || bad "fetch-merge: $o"
cp "$W/t/scope.manifest" "$W/t/keep"; cp "$W/dir.manifest" "$W/t/scope.manifest"
FAKE_GH_LOG="$W/ghlog" PATH="$W/bin:$PATH" sh "$W/t/fetch-scope-commits.sh" a b >/dev/null 2>&1
grep -q "path=drivers/gpu/drm/amd/pm/swsmu/smu14&" "$W/ghlog" && ok fetch-dir-entry-queried || bad "fetch-dir-entry: $(cat "$W/ghlog")"
cp "$W/t/keep" "$W/t/scope.manifest"
echo old > "$W/out"
FAKE_GH_FAIL=1 PATH="$W/bin:$PATH" sh "$W/t/fetch-scope-commits.sh" a b "$W/out" >/dev/null 2>&1; rc=$?
[ $rc -eq 1 ] && [ "$(cat "$W/out")" = old ] && ok fetch-api-fail-keeps-output || bad "fetch-api-fail rc=$rc"
sh_f 2025 >/dev/null 2>&1; [ $? -eq 2 ] && ok fetch-usage || bad fetch-usage
PATH="/usr/bin:/bin" sh "$W/t/fetch-scope-commits.sh" a b >/dev/null 2>&1; [ $? -eq 2 ] && ok fetch-no-gh || bad fetch-no-gh
rm "$W/t/scope.manifest"
m=$(PATH="$W/bin:$PATH" sh "$W/t/fetch-scope-commits.sh" a b 2>&1); rc=$?
[ $rc -eq 2 ] && echo "$m" | grep -q "next to this script" && ok fetch-no-manifest || bad fetch-no-manifest
m=$(sh "$here/strix-delta-scan.sh" "$W/a" "$W/b" "$W/nope" 2>&1); echo "$m" | grep -q "third argument" && ok scan-manifest-hint || bad scan-manifest-hint
sh_f 2025 2>&1 | grep -q "e.g." && ok fetch-usage-example || bad fetch-usage-example
exit $fail
