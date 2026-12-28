# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_mutate.py IN OUT CASE: write OUT, the manifest IN spoiled in one named way.
import json, sys
m = json.load(open(sys.argv[1])); case = sys.argv[3]
f = m["sets"][0]["files"][0]
if case == "notjson": open(sys.argv[2], "w").write("{ this is not json"); sys.exit(0)
if case == "schema2": m["schema"] = 2
elif case == "slash": f["name"] = "../evil.bin"
elif case == "dotdot": f["name"] = "a..b.bin"
elif case == "http": f["url"] = "http://fw.invalid/gc_a.bin"
elif case == "shortsha": f["sha256"] = "abc123"
elif case == "ambiguous": m["devices"][1]["id"] = m["devices"][0]["id"]
elif case == "conflict": m["sets"][1]["files"][0]["name"] = f["name"]
elif case == "shared": m["sets"][1]["files"].append(dict(f))
elif case == "dupname": m["sets"][0]["files"].append(dict(f))
elif case == "nosize": del f["size"]
elif case == "negsize": f["size"] = -5
elif case == "strver": m["version"] = "1.2.3"
elif case == "baddevice": m["devices"][0]["set"] = "nosuchset"
elif case == "baddir": m["install_dir"] = "../up"
else: sys.exit("unknown case " + case)
json.dump(m, open(sys.argv[2], "w"))
