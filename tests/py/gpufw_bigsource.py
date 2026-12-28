# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_bigsource.py DIR: a source file far larger than the size its manifest pins (a stand-in, not
# firmware), and the manifest that names it by file:// address, for a run through the real fetch(1).
import hashlib, json, os, sys

d = sys.argv[1]
PINNED_BYTES = 5000
COPIES = 3000
body = b"x" * PINNED_BYTES
open(os.path.join(d, "a.bin"), "wb").write(body * COPIES)
m = {"schema": 1, "vendor": "amd", "package": "p", "version": {"string": "1.0.0", "major": 1, "minor": 0, "patch": 0},
     "revision": "r", "install_dir": "amdgpu",
     "sets": [{"name": "s", "files": [{"name": "a.bin", "url": "file://" + os.path.join(d, "a.bin"), "size": PINNED_BYTES,
                                       "sha256": hashlib.sha256(body).hexdigest(), "optional": False}]}],
     "devices": []}
json.dump(m, open(os.path.join(d, "m.json"), "w"))
