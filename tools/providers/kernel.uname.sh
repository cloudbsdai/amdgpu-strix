# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# kernel provider: the running kernel. The key is arch + uname -K + ident,
# because CURRENT has no stable KBI.
kernel_k() { uname -K; }
kernel_ident() { uname -i; }
kernel_arch() { uname -m; }
cpu_model() { sysctl -n hw.model 2>/dev/null; }
