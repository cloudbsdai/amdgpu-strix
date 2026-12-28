# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# gpufw_delegated.py TOOL SCRATCH: with the process pretending to be root run by doas, every option
# that would let the caller steer the run is refused with status 2 and runs nothing; without the
# doas variable the same options work. No real root is needed: geteuid is replaced.
import importlib.machinery, importlib.util, os, sys
tool, scratch = sys.argv[1], sys.argv[2]
loader = importlib.machinery.SourceFileLoader("gpufw_tool", tool)
spec = importlib.util.spec_from_loader("gpufw_tool", loader)
g = importlib.util.module_from_spec(spec)
loader.exec_module(g)
from gpufwlib import transfer
marker = os.path.join(scratch, "delegated-marker")
script = os.path.join(scratch, "delegated-fetcher.sh")
open(script, "w").write("#!/bin/sh\ntouch '%s'\nexit 1\n" % marker)
os.chmod(script, 0o700)
os.environ.pop("DOAS_USER", None)
os.environ.pop("SUDO_USER", None)
os.environ.pop("GPUFW_MANIFEST", None)
g.os.geteuid = lambda: 0
bad = []
# root on its own account (no doas variable): options allowed, not refused for delegation
g.check_delegated(g.parse(["--fetcher", script, "fetch"]))
os.environ["DOAS_USER"] = "alice"
for opts in (["--fetcher", script], ["--manifest", "/x.json"], ["--root", "/usr/local/etc"], ["--from", "/home/alice"]):
    try:
        g.check_delegated(g.parse(opts + ["fetch"]))
        bad.append("not refused: %s" % opts)
    except g.Fail as e:
        if e.status != g.EXIT_USAGE:
            bad.append("wrong status for %s" % opts)
g.check_delegated(g.parse(["--id", "1002:150e", "fetch"]))  # the plain run is allowed
os.environ["GPUFW_MANIFEST"] = "/home/alice/m.json"
os.environ["DOAS_USER"] = "alice"
try:
    g.check_delegated(g.parse(["fetch"]))
    bad.append("GPUFW_MANIFEST not refused")
except g.Fail:
    pass
os.environ.pop("DOAS_USER", None)
if transfer.fetch_program() != transfer.FETCH_PROGRAM_ABSOLUTE:
    bad.append("not delegated, the fetch program is still the absolute one")
os.environ["DOAS_USER"] = "alice"
if transfer.fetch_program() != transfer.FETCH_PROGRAM_ABSOLUTE:
    bad.append("delegated run must use the fixed fetch(1) path, got %s" % transfer.fetch_program())
if os.path.exists(marker):
    bad.append("the caller's fetcher ran")
if bad:
    sys.exit("; ".join(bad))
print("ok")
