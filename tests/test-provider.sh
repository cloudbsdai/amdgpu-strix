#!/bin/sh
# test-provider.sh - the AMD provider registers with the shared GPU provider registry
# (gpuprobe, as built by intel-xe) with no change to shared code except one import line.
# SPDX-License-Identifier: BSD-2-Clause
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
shared=${GPUPROBE_DIR:-$root/../intel-xe/tools/gpuprobe}
command -v python3 >/dev/null 2>&1 || { echo "python3 missing: install it (make install-deps)"; exit 1; }
if [ ! -d "$shared" ]; then
	echo "skipped: the shared gpuprobe package is not at $shared (set GPUPROBE_DIR)"
	exit 0
fi
work=$(mktemp -d "${TMPDIR:-$root/tmp}/provider.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT HUP INT TERM
mkdir -p "$work/gpuprobe"
cp -R "$shared"/. "$work/gpuprobe/"
rm -rf "$work/gpuprobe/__pycache__" "$work/gpuprobe/providers/__pycache__"
cp "$root/tools/gpuprobe/providers/amd.py" "$work/gpuprobe/providers/"
mkdir -p "$work/gpuprobe/data/amd"
cp "$root/tools/gpuprobe/data/amd/flags.tsv" "$work/gpuprobe/data/amd/"
echo "from . import amd  # noqa: F401" >> "$work/gpuprobe/providers/__init__.py"
# the provider as dropped into the shared package: STRIX_MANIFEST unset, no manifest anywhere
env -u STRIX_MANIFEST PYTHONDONTWRITEBYTECODE=1 \
	python3 -I -B "$here/py/provider_test.py" "$work" - "" "" "" "$root/firmware/devices.manifest" || exit 1
STRIX_MANIFEST=$root/firmware/devices.manifest PYTHONDONTWRITEBYTECODE=1 \
	python3 -I -B "$here/py/provider_test.py" "$work" "$root/firmware/devices.manifest" \
	"$root/docs/schemas/proposals/gpu-probe-1.schema.json" "$shared/../../tests/validate.py" "$shared/../../docs/schemas/samples/dg2.json"
