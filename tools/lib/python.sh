# shellcheck shell=sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# Inlined in the bootstrap installer and sourced by the packaged tool.
# The process needs a host interpreter. A full alternate installation also
# needs the target package for its next boot. Never run target code as host root.
# python3 is a metaport (version 3_4, for example). Query the package
# selected by its relative link, without executing anything in the target.
target_python_ready() (
	bin=$1/usr/local/bin
	link=$(readlink "$bin/python3") || return 1
	case $link in python3.*) minor=${link#python3.} ;; *) return 1 ;; esac
	case $minor in ''|*[!0-9]*) return 1 ;; esac
	minimum_minor=9
	[ "$minor" -ge "$minimum_minor" ] && [ -x "$bin/$link" ] || return 1
	version=$(pkg -r "$1" query %v "python3$minor" 2>/dev/null) || return 1
	case $version in "3.$minor".*) return 0 ;; *) return 1 ;; esac
)

python_ready() {
	if [ "$2" = install ] && [ -n "$1" ]; then
		target_python_ready "$1" || return 1
	fi
	python3 -IB -c 'import fcntl, hashlib, json, resource, selectors, sys
sys.exit(sys.version_info < (3, 9))' >/dev/null 2>&1
}

python_consent() {
	[ -z "$1" ] || return 0
	printf 'Run %s? [y/N] ' "$python_command" >&2
	read -r answer 2>/dev/null </dev/tty || return 1
	case $answer in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

python_package() {
	if [ -n "$1" ]; then
		pkg -r "$1" install -y python3
	else
		pkg install -y python3
	fi
}

# Arguments are target root, command, dry-run flag and explicit consent.
require_python() {
	python_command="pkg${1:+ -r $1} install -y python3"
	# rc and devd may start with only the base directories on PATH.
	[ -n "$1" ] || PATH=$PATH:/usr/local/bin
	python_ready "$1" "$2" && return 0
	if [ "$2" = install ] && [ -z "$3" ] && python_consent "$4"; then
		if python_package "$1" && python_ready "$1" "$2"; then return 0; fi
	fi
	echo "Python 3.9 or newer is required to run the firmware tools. Run: $python_command" >&2
	if [ -n "$1" ] && ! python_ready "" host; then
		echo "The running system also needs Python. Run: pkg install -y python3" >&2
	fi
	return 1
}
