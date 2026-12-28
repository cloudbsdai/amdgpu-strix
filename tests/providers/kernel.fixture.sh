# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# kernel provider: key=value lines (K, IDENT, ARCH, CPU) in STRIX_KERNEL_FILE.
_kf() { sed -n "s/^$1=//p" "${STRIX_KERNEL_FILE:-/dev/null}" | sed -n 1p; }
kernel_k() { _kf K; }
kernel_ident() { _kf IDENT; }
kernel_arch() { _kf ARCH; }
cpu_model() { _kf CPU; }
