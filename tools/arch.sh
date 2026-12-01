#!/bin/sh
# arch.sh [ARCH]: print the architecture to build and test for: amd64 or arm64.
# The one definition of the default. The argument, then the ARCH environment
# variable, then this machine (uname -m); Linux spellings are normalised.
# SPDX-License-Identifier: BSD-2-Clause
case ${1:-} in -h|--help) echo "usage: arch.sh [amd64|arm64]  (default: \$ARCH, then this machine)"; exit 0 ;; esac
a=${1:-${ARCH:-}}
[ -n "$a" ] || a=$(uname -m)
case $a in
amd64|x86_64) echo amd64 ;;
arm64|aarch64) echo arm64 ;;
*) echo "the architecture '$a' is not supported; this package builds and tests for amd64 or arm64. Run again with ARCH=amd64 or ARCH=arm64 (for example: make test ARCH=amd64)" >&2; exit 2 ;;
esac
