# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# test provider: records every kldload instead of doing one.
kld_load() { echo loaded >> "$STRIX_KLD_LOG"; return 0; }
