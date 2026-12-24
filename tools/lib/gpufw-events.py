# gpufw-events.py: read the lines of gpufw --jsonl on standard input and print one line per file event:
# NAME, ACTION, REASON (- when none) and ok or fail, separated by tabs. The shell never reads the JSON itself.
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
import json
import sys

EVENT_FILE = "file"
NO_REASON = "-"
NOT_TRIED = "not-tried"   # what the glue calls a file the fetch never started
OK = "ok"
FAIL = "fail"

for line in sys.stdin:
    try:
        ev = json.loads(line)
    except ValueError:
        continue
    if not isinstance(ev, dict) or ev.get("event") != EVENT_FILE:
        continue
    reason = NOT_TRIED if ev.get("tried") is False else str(ev.get("reason") or NO_REASON)
    print("\t".join((str(ev.get("name", "")), str(ev.get("action", "")), reason, OK if ev.get("ok") else FAIL)))
