#!/bin/sh
# run.sh - run every test script in this directory and exit nonzero if any fails.
# SPDX-License-Identifier: BSD-2-Clause
# usage: run.sh        (scratch directories honour TMPDIR; the repository tmp/
# is used for the build tools tests when TMPDIR is unset)
here=$(cd "$(dirname "$0")" && pwd)
fail=0
for t in "$here"/test-*.sh; do
	echo "== $(basename "$t")"
	sh "$t" || { echo "FAILED: $(basename "$t")"; fail=1; }
done
[ $fail -eq 0 ] && echo "all test scripts passed" || echo "some test scripts failed"
exit $fail
