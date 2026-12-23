# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_fixture.py DIR: write a stand-in source (DIR/src) and the manifest that pins it
# (DIR/manifest.json). The files are NOT firmware.
import hashlib, json, os, sys
d = sys.argv[1]
os.makedirs(os.path.join(d, "src"), exist_ok=True)
def mk(name, n):
    body = ("STAND-IN, NOT FIRMWARE: %s\n" % name + "line\n" * n).encode()
    open(os.path.join(d, "src", name), "wb").write(body)
    return {"name": name, "url": "https://fw.invalid/%s" % name, "size": len(body),
            "sha256": hashlib.sha256(body).hexdigest(), "optional": name.startswith("opt")}
strix = [mk("gc_a.bin", 40), mk("gc_b.bin", 70), mk("opt_c.bin", 10)]
other = [mk("other_d.bin", 30)]
m = {"schema": 1, "vendor": "amd", "package": "fixture", "version": {"string": "1.2.3", "major": 1, "minor": 2, "patch": 3},
     "revision": "0123456789abcdef0123456789abcdef01234567", "install_dir": "amdgpu",
     "sets": [{"name": "strix", "description": "fixture", "files": strix}, {"name": "other", "files": other}],
     "devices": [{"id": "1002:150e", "name": "Strix", "set": "strix"}, {"id": "1002:7480", "set": "other"}]}
json.dump(m, open(os.path.join(d, "manifest.json"), "w"), indent=1)
