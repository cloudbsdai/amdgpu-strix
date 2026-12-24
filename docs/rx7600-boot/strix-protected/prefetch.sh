#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
#
# testboot payload "strix-protected", host side. It is the payload "strix" of the kit, unchanged, plus the protection of the kit
# (../protection/protect.sh, unchanged): check, prefetch, stage and precheck run the payload strix first or last, and the
# protection's copy, stage and precheck beside it. Called by testboot(8):
#   prefetch.sh check | prefetch OUTDIR | stage MNT | precheck MNT
set -eu
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin
LC_ALL=C
export PATH LC_ALL
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STRIX=$HERE/../strix/prefetch.sh
PROT=$HERE/../protection
die() { echo "payload strix-protected: $1" >&2; exit 1; }
[ -f "$STRIX" ] || die "$STRIX is missing: this payload is made beside the kit's payload strix by make-kit.sh"
. "$PROT/protect.sh"
case ${1:-} in
check) sh "$STRIX" check ;;
prefetch)
	sh "$STRIX" prefetch "${2:?}"
	prot_copy "$2"
	;;
stage)
	prot_stage "${2:?}"
	sh "$STRIX" stage "$2"
	echo "panic tunables, rc supervisor, early dead-man and software watchdog are in the clone"
	;;
precheck)
	prot_precheck "${2:?}"
	sh "$STRIX" precheck "$2"
	echo "tunables, supervisor, dead-man and watchdog are as pinned, and the strix payload is complete"
	;;
*) echo "usage: prefetch.sh check | prefetch OUTDIR | stage MNT | precheck MNT" >&2; exit 2 ;;
esac
