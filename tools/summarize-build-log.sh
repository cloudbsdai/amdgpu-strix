#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
#
# summarize-build-log.sh - reduce a drm-kmod build log to the lines that say
# whether the build worked.
#
# Part of the amdgpu Strix Point tooling.
#
# usage:
#   summarize-build-log.sh <build.log> [<module-dir>]
#
# A drm-kmod build log is mostly compiler command lines: megabytes of it, and
# none of it evidence.  What matters is the exit status, the modules produced,
# the compile diagnostics, and the errors.  This prints those and nothing else,
# so the result can be kept in a repository instead of the raw log.
#
# The module list is taken from the module directory the build staged into, not
# from the text of the log: a command line that mentions a module name does not
# mean the module was produced.  When no module directory is given, the
# section is left out rather than guessed at.
#
# The build's exit status is mandatory.  The build wrapper writes an
# ALL_EXIT=, OBJ_EXIT= or PORT_EXIT= marker; a log without one is a build that
# was killed or truncated, and this tool says so and fails.  A build that
# reported a nonzero status is a failed build, and this tool fails too.
#
# The log path is printed by basename only.  The full path is host-local and
# not something a tracked file should carry.
#
# Exit status: 0 when the build succeeded, 1 on a usage or tool error, and 2
# when the log shows the build failed.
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
[ $# -le 2 ] || usage

log=$1
moddir=${2:-}
[ -f "$log" ] || die "no such log: $log"

echo "log: ${log##*/}"
echo "bytes: $(wc -c < "$log" | tr -d ' ')"
echo "lines: $(wc -l < "$log" | tr -d ' ')"
echo

echo "compile diagnostics (error:/warning:), excluding the compiler command lines:"
grep -i -e 'error:' -e 'warning:' "$log" \
	| grep -v -e '^cc  ' -e '^ *cc  ' \
	| cut -c1-200 \
	| sort | uniq -c | sort -rn
echo

if [ -n "$moddir" ]; then
	echo "modules staged:"
	if [ -d "$moddir" ]; then
		find "$moddir" -name '*.ko' -type f | sed "s|^.*/||" | sort -u \
			| sed 's/^/  /'
	else
		echo "  (no such directory: $moddir)" >&2
		exit 1
	fi
	echo
fi

status=$(grep -o -E -e 'ALL_EXIT=[0-9]+' -e 'OBJ_EXIT=[0-9]+' -e 'PORT_EXIT=[0-9]+' \
	"$log" | tail -1)
if [ -z "$status" ]; then
	echo "$PROG: no build exit status in ${log##*/};" \
	    "the build was killed or the log is truncated" >&2
	exit 1
fi

echo "exit status: $status"

if [ "${status##*=}" -ne 0 ]; then
	echo "$PROG: the build failed ($status)" >&2
	exit 2
fi
exit 0
