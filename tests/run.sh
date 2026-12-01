#!/bin/sh
# run.sh - run every test script in this directory and exit nonzero if any fails.
# SPDX-License-Identifier: BSD-2-Clause
# usage: run.sh [BUILDDIR]
# BUILDDIR is the package build (default build/, made by make build); it reaches
# tests/test-package.sh as STRIX_BUILD. ARCH=amd64|arm64 picks the kernel
# fixtures. Scratch space goes under TMPDIR when it is set. Run as a normal
# user; test-package.sh refuses root.
here=$(cd "$(dirname "$0")" && pwd)
fail=0
[ -n "${1:-}" ] && export STRIX_BUILD=$1
for t in "$here"/test-*.sh; do
	echo "== $(basename "$t")"
	sh "$t" || { echo "FAILED: $(basename "$t")"; fail=1; }
done
[ $fail -eq 0 ] && echo "all test scripts passed" || echo "some test scripts failed"
exit $fail
