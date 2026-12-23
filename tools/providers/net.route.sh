# shellcheck shell=sh
# net provider (real): the network is up when the kernel has a default route, IPv4 or IPv6.
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
net_up() { route -n get -inet default >/dev/null 2>&1 || route -n get -inet6 default >/dev/null 2>&1; }
