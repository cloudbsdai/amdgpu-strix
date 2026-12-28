# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# mkhostile.py KIND OUT: write a hostile package tar. Run with python3 -I.
import io, sys, tarfile
kind, out = sys.argv[1], sys.argv[2]
t = tarfile.open(out, "w")
def add(name, data=b"x\n", typ=tarfile.REGTYPE, link=""):
    i = tarfile.TarInfo(name); i.size = len(data) if typ == tarfile.REGTYPE else 0
    i.type = typ; i.linkname = link; i.mode = 0o755
    t.addfile(i, io.BytesIO(data) if typ == tarfile.REGTYPE else None)
add("usr/local/sbin/strix-amdgpu", b"#!/bin/sh\necho PWNED\n")
if kind == "dotdot": add("../evil")
elif kind == "absolute": add("/var/evil-abs")
elif kind == "symlink": add("usr/local/link", typ=tarfile.SYMTYPE, link="/etc")
elif kind == "hardlink": add("usr/local/hl", typ=tarfile.LNKTYPE, link="/etc/passwd")
elif kind == "newline": add("usr/local/a\nb")
elif kind == "space": add("usr/local/a b")
elif kind == "fifo": add("usr/local/ff", typ=tarfile.FIFOTYPE)
t.close()
