# gpufw_manifests_unit.py: the manifest directory of gpufw, one manifest per provider: where it is looked
# for (beside the tool, or the fixed installed path for a root run on behalf of another user) and which
# manifest a command uses. Loads the tool as a module; no process is run.
# SPDX-License-Identifier: BSD-2-Clause
import importlib.machinery
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PATH = os.path.join(HERE, "..", "..", "tools", "gpufw.py")
LOADER = importlib.machinery.SourceFileLoader("gpufw_tool", PATH)
SPEC = importlib.util.spec_from_loader("gpufw_tool", LOADER)
G = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(G)
from gpufwlib import parsing

fails = 0


def check(name, got, want):
    global fails
    if got == want:
        print("ok   %s" % name)
    else:
        print("FAIL %s (got %r, want %r)" % (name, got, want))
        fails += 1


import tempfile

FIXED = getattr(parsing, "FIXED_MANIFEST_DIR", None)
manifest_dir = getattr(parsing, "manifest_dir", None)
check("the tool names the fixed installed manifest directory", isinstance(FIXED, str) and FIXED.endswith("manifests"), True)
check("the tool has a manifest_dir function", callable(manifest_dir), True)
if callable(manifest_dir) and FIXED:
    with tempfile.TemporaryDirectory() as t:
        beside = os.path.join(t, "share", "gpufw", "manifests")
        os.makedirs(beside)
        tool = os.path.join(t, "sbin", "gpufw")
        check("an ordinary run looks beside the tool, by the path it was run as", manifest_dir(False, tool), beside)
        check("a root run for another user looks only in the fixed installed directory", manifest_dir(True, tool), FIXED)
    with tempfile.TemporaryDirectory() as bare:
        check("an ordinary run with no directory beside the tool uses the fixed one",
              manifest_dir(False, os.path.join(bare, "sbin", "gpufw")), FIXED)
sys.exit(1 if fails else 0)
