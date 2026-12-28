#!/bin/sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# Run on the protected test seat with the real package already installed.
# --attach takes the PCI address of an unbound display device. Never detach a card.
set -eu
PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin
export PATH
umask 077
usage() {
	echo "usage: $0 [--dry-run] [--attach pciD:B:S:F] [--rc-start] NEW_DIRECTORY 1002:DEVICE HTTPS_PREBUILT_DIRECTORY" >&2
	exit 2
}
dry= address= start=
while [ "$#" -gt 0 ]; do
	case $1 in
	--dry-run) dry=yes ;;
	--attach) shift; address=${1:-}; echo "$address" | grep -Eq '^pci[0-9]+(:[0-9]+){3}$' || usage ;;
	--rc-start) start=yes ;;
	*) break ;;
	esac
	shift
done
[ "$#" = 3 ] || usage
out=$1 id=$2 release=${3%/}
echo "$id" | grep -Eq '^1002:[0-9a-f]{4}$' || usage
case $release in https://?*) ;; *) usage ;; esac
case $release in *[!A-Za-z0-9.:_/-]*) usage ;; esac
case $out in /*) ;; *) usage ;; esac
case $out in *[!A-Za-z0-9_./-]*) usage ;; esac
[ -n "$dry" ] || mkdir -m 700 "$out"
root=$out/firmware
integrity=4
event_wait_seconds=30

# Each record survives a later failure. A missing exit line identifies an interrupted step.
record() {
	label=$1; shift
	echo "$label: $*"
	[ -z "$dry" ] || return 0
	log=$out/$label.log
	printf 'command=%s\n' "$*" > "$log"
	status=0
	"$@" >> "$log" 2>&1 || status=$?
	printf '\nexit=%s\n' "$status" >> "$log"
	return "$status"
}

remove_one() {
	for file in "$root"/amdgpu/*.bin; do
		[ -f "$file" ] || continue
		mv -v "$file" "$out/original.bin"
		return $?
	done
	return 1
}

# Exercise the installed verification function without a source-build fallback.
prebuilt() {
	env -i PATH="$PATH" TMPDIR="$out" sh -eu -c '
		PROG=strix-amdgpu
		LIBEXEC=/usr/local/libexec/strix-amdgpu
		SHARE=/usr/local/share/strix-amdgpu
		STRIX_ROOT=$TMPDIR
		. "$LIBEXEC/lib.sh"
		. "$LIBEXEC/providers/fetch.fetch.sh"
		. "$LIBEXEC/providers/kmod.build.sh"
		mkwork
		. "$LIBEXEC/providers/kernel.uname.sh"
		K_ARCH=$(kernel_arch); K_K=$(kernel_k); K_IDENT=$(kernel_ident)
		STRIX_PREBUILT_URL=$1
		kb_prebuilt "$TMPDIR/modules"
		cp "$WORK/pre/index" "$TMPDIR/index"
		cat "$TMPDIR/modules/build.json"
	' sh "$1"
}

wrong_signature() {
	printf 'invalid signature\n' > "$out/index.sig" || return 1
	prebuilt "file://$out"
}

attach_event() {
	service devd status || return 1
	pciconf -l | awk -v bus="@$1:" -v device="device=0x${id#*:}" '
		/^none[0-9]+@/ && index($1,bus) && /class=0x03/ && /vendor=0x1002/ && index($0, " " device) {print; found=1}
		END {exit !found}' || return 1
	offset=$(stat -f %z /var/log/messages) || return 1
	devctl attach "$1" || return 1
	elapsed=0
	while [ "$elapsed" -lt "$event_wait_seconds" ]; do
		tail -c "+$((offset + 1))" /var/log/messages |
		    grep -F "hook event: vendor 0x1002 device 0x${id#*:} class" && return 0
		sleep 1
		elapsed=$((elapsed + 1))
	done
	echo "No matching devd hook event in /var/log/messages"
	return 1
}

unset GPUFW_CONFIG GPUFW_MANIFEST
record firmware-fetch gpufw --provider amdgpu --id "$id" --root "$root" fetch --jsonl
record remove-pin remove_one
record repair gpufw --provider amdgpu --id "$id" --root "$root" fetch --jsonl
record verify gpufw --provider amdgpu --id "$id" --root "$root" verify --jsonl
record signed-prebuilt prebuilt "$release"
rc=0
record refuse-signature wrong_signature || rc=$?
if [ -z "$dry" ]; then
	[ "$rc" = "$integrity" ] && grep -q 'failed its signature check' "$log" || exit 1
fi
if [ -n "$address" ]; then
	record devd attach_event "$address"
else
	echo 'devd attach disabled (use --attach pciD:B:S:F)'
fi
if [ -n "$start" ]; then
	record rc-start /usr/local/etc/rc.d/strix_amdgpu start
else
	echo 'rc start disabled (use --rc-start)'
fi
