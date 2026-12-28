#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# preflight.sh [--json] --purpose PURPOSE: say what this checkout needs and lacks.
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
json= purpose=
while [ $# -gt 0 ]; do
	case $1 in -h|--help) echo "usage: preflight.sh [--json] --purpose PURPOSE"; exit 0 ;; --json) json=1 ;; --purpose) shift; purpose=$1 ;; esac
	shift
done
missing=
res=
for t in sh tar fetch sha256 mandoc python3 awk find openssl; do
	if command -v "$t" >/dev/null 2>&1; then ok=true; else ok=false; missing="$missing $t"; fi
	res="$res${res:+,}{\"tool\":\"$t\",\"found\":$ok}"
done
if [ -n "$json" ]; then
	printf '{"purpose":"%s","ready":%s,"tools":[%s]}\n' "$purpose" "$([ -z "$missing" ] && echo true || echo false)" "$res"
else
	printf 'purpose: %s\n' "$purpose"
	for t in sh tar fetch sha256 mandoc python3 awk find openssl; do
		if command -v "$t" >/dev/null 2>&1; then printf '  ok       %s\n' "$t"; else printf '  MISSING  %s\n' "$t"; fi
	done
	[ -z "$missing" ] || printf 'missing:%s\nnext: make install-deps\n' "$missing"
fi
[ -z "$missing" ]
