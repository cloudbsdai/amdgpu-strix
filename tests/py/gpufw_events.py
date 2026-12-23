# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_events.py FILE: check a gpufw --jsonl stream against the rules of
# schema/gpufw-event-1.schema.json that the small validator cannot read (the per-event
# required fields). Exit 0 when every line holds; else name the line and the field.
import json, sys
FILE_KEYS = ("set", "name", "action", "ok", "reason", "size", "sha256")
SUMMARY_KEYS = ("tool", "command", "dry_run", "ok", "exit", "root", "install_dir", "revision", "counts")
lines = [l for l in open(sys.argv[1]).read().splitlines() if l.strip()]
if not lines:
    sys.exit("no lines")
for n, l in enumerate(lines, 1):
    d = json.loads(l)
    need = FILE_KEYS if d.get("event") == "file" else SUMMARY_KEYS if d.get("event") == "summary" else None
    if need is None:
        sys.exit("line %d: unknown event %r" % (n, d.get("event")))
    for k in need:
        if k not in d:
            sys.exit("line %d: %s event lacks %s" % (n, d["event"], k))
    if d["event"] == "summary" and "files" in d:
        sys.exit("line %d: summary carries files" % n)
if json.loads(lines[-1]).get("event") != "summary":
    sys.exit("the last line is not the summary")
print("valid")
