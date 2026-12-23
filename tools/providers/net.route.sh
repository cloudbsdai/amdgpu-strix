# shellcheck shell=sh
# net provider (real): the network is up when the kernel has a default route.
# SPDX-License-Identifier: BSD-2-Clause
net_up() { route -n get default >/dev/null 2>&1; }
