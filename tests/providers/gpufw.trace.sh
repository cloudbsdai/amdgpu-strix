#!/bin/sh
# test stand-in for gpufw: logs the call in the sequence log, then runs the real gpufw
# ($STRIX_GPUFW_REAL), so the order of the hook's calls can be read back.
# SPDX-License-Identifier: BSD-2-Clause
echo "gpufw $*" >> "$STRIX_SEQ_LOG"
exec python3 -I -B "$STRIX_GPUFW_REAL" "$@"
