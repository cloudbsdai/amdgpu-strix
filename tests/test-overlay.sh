#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Replay the production overlay against a locally supplied, verified distfile.
set -eu
SRC=$(cd "$(dirname "$0")/.." && pwd)
archive=${STRIX_TEST_DRM_ARCHIVE:-}
if [ -z "$archive" ]; then
	echo 'skipped: set STRIX_TEST_DRM_ARCHIVE to a local pinned drm-kmod distfile'
	exit 0
fi

T=$(mktemp -d "${TMPDIR:-/var/tmp}/overlay-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
PROG=test-overlay
STRIX_ROOT=$T/root
LIBEXEC=$SRC/tools/lib
SHARE=$SRC/firmware
. "$LIBEXEC/lib.sh"
. "$SRC/tools/providers/kmod.build.sh"

[ -r "$archive" ] || die 1 "cannot read distfile $archive"
[ "$(size_of "$archive")" = "$(pin size)" ] && [ "$(sha_of "$archive")" = "$(pin sha256)" ] ||
	die 1 "distfile does not match the drm-kmod size and SHA-256 in build.pins"
echo 'ok   overlay distfile matches the pin'
tag=$(pin tag)
dc=drivers/gpu/drm/amd/display/dc/resource/dcn401/dcn401_resource.c
cp -R "$SRC/overlay/patches" "$T/patches"
cp "$SRC/overlay/series" "$T/patches/series"
SHARE=$T

guarded_call() {
	awk '
		/^void dcn401_prepare_mcache_programming\(/ { in_function = 1 }
		in_function && /if \(dc->debug.using_dml21\) \{/ { step = "branch" }
		in_function && step == "branch" && /DC_FP_START\(\)/ { step = "guard" }
		{ calls += gsub(/dml2_prepare_mcache_programming/, "&") }
		in_function && step == "guard" && /dml2_prepare_mcache_programming\(/ { step = "call" }
		in_function && step == "call" && /DC_FP_END\(\)/ { step = "end" }
		in_function && /^}/ { in_function = 0 }
		END { exit (calls != 1 || step != "end") }
	' "$1"
}
for arch in amd64 arm64; do
	mkdir "$T/$arch"
	tar -xzf "$archive" -C "$T/$arch" --no-same-owner
	tree=$T/$arch/drm-kmod-$tag
	cp "$tree/$dc" "$T/dcn401-base.c"
	kb_patch "$tree" "$arch"
	echo "ok   overlay series applies on $arch"
	guarded_call "$tree/$dc" || die 1 "DCN401 call is outside the floating-point guard on $arch"
	echo "ok   overlay encloses the DCN401 call on $arch"
done

# Shift the call inside the target block. A line-number-only insertion could
# still apply here and leave DC_FP_END before the end of the call.
mkdir "$T/drift"
tar -xzf "$archive" -C "$T/drift" --no-same-owner
tree=$T/drift/drm-kmod-$tag
sed '/^[[:space:]]*dml2_prepare_mcache_programming(dc, context,$/i\
		/* Source drift inside the guard target. */
' "$T/dcn401-base.c" > "$tree/$dc"
if (kb_patch "$tree" amd64) > "$T/drift.log" 2>&1; then
	die 1 "overlay accepted the shifted DCN401 source"
fi
grep -Fq 'overlay patch patch-dcn401-mcache-fp.diff does not apply' "$T/drift.log" ||
	die 1 "$(cat "$T/drift.log")"
echo 'ok   overlay refuses source drift inside the DCN401 guard target'

cp "$T/amd64/drm-kmod-$tag/$dc" "$T/extra.c"
echo 'dml2_prepare_mcache_programming(dc, context, params);' >> "$T/extra.c"
if guarded_call "$T/extra.c"; then die 1 "second call accepted"; fi
echo 'ok   overlay rejects an additional call'
