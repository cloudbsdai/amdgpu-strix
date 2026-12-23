# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# test provider: the network is up unless STRIX_NET_DOWN is set.
net_up() { [ -z "${STRIX_NET_DOWN:-}" ]; }
