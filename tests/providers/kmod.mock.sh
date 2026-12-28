# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# kmod provider (mock): "builds" a placeholder from the verified src.txz. It
# never produces a loadable module and installs outside /boot/modules.
kmod_dir() { printf '%s\n' "$STATE/mock-modules"; }
kmod_build() { # kmod_build SRCDIR OUT ARCH K IDENT
	printf 'MOCK-KMOD arch=%s K=%s ident=%s built-from=src\n' "$3" "$4" "$5" > "$2"
}
