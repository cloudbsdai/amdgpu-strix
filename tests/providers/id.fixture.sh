# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# id provider: STRIX_UID stands in for the uid.
id_uid() { printf '%s\n' "${STRIX_UID:-1001}"; }
