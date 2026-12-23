# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_get.py FILE [KEY]: with no KEY, print one "name action reason" line per file of a
# gpufw --json result; with KEY (dotted), print that value.
import json, sys
d = json.load(open(sys.argv[1]))
if len(sys.argv) > 2:
    for k in sys.argv[2].split("."):
        d = d[k]
    print(json.dumps(d) if isinstance(d, (dict, list, bool)) else d)
else:
    for f in d["files"]:
        print(f["name"], f["action"], f["reason"] or "-")
