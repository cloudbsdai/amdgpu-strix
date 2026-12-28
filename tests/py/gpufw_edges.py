# SPDX-License-Identifier: BSD-2-Clause
import importlib.machinery
import importlib.util
import json
import sys
from unittest.mock import patch
from pathlib import Path

tool, work = sys.argv[1:]
loader = importlib.machinery.SourceFileLoader("gpufw", tool)
g = importlib.util.module_from_spec(importlib.util.spec_from_loader("gpufw", loader))
loader.exec_module(g)
from gpufwlib import common, installation, parsing, transfer
base = Path(work)
source = base / "fix/src"
m = g.load_manifest(base / "fix/manifest.json")
required, later, optional = m["sets"][0]["files"]
root = base / "edges"
dest = root / "amdgpu"
dest.mkdir(parents=True)
args = g.parse(["--root", str(root), "fetch"])
args.cfg = g.read_config(base / "missing.conf")
failed = []


def check(name, passed):
    print("ok  " if passed else "FAIL", name)
    if not passed:
        failed.append(name)


def refused(reader, path):
    try:
        reader(path)
    except g.Fail:
        return True
    return False


def convert(path):
    return g.convert(path, g.VERSION, "amd", "fixture", "amdgpu")


large = base / "large"
limit = 1 << 20
large.write_bytes(b"#" + b"a" * limit)
check("config-size-limit", refused(g.read_config, large))
large.write_bytes(Path(tool).parent.parent.joinpath("firmware/devices.manifest").read_bytes() + large.read_bytes())
check("convert-size-limit", refused(convert, large))
large.write_bytes(json.dumps(m).encode() + b" " * limit)
check("manifest-size-limit", refused(g.load_manifest, large))
try:
    convert("/dev/null")
except g.Fail as error:
    check("convert-regular-only", "regular file" in error.message)
else:
    check("convert-regular-only", False)
with patch.object(g.os, "geteuid", return_value=0), patch.dict(g.os.environ, {"DOAS_USER": "fixture"}):
    try:
        g.check_delegated(g.parse(["convert", "input"]))
    except g.Fail as error:
        check("delegated-convert", error.status == g.EXIT_USAGE)
    else:
        check("delegated-convert", False)


for f in (required, optional, later):
    f["url"] = (root / f["name"]).as_uri()
(root / later["name"]).write_bytes((source / later["name"]).read_bytes())
files = [required, optional, later]
out = g.Output("json")
if not Path(transfer.fetch_program()).is_file():
    # Mirror fetch(1)'s English diagnostic on systems without FreeBSD fetch.
    program = base / "fetch"
    program.write_text("""#!/bin/sh
for arg do
    if [ "$prev" = -o ]; then dest=$arg; fi
    prev=$arg
done
src=${arg#file://}
[ -f "$src" ] || { echo "fetch: $arg: No such file or directory" >&2; exit 1; }
cp "$src" "$dest"
""")
    program.chmod(0o700)
    transfer.FETCH_PROGRAM_ABSOLUTE = str(program)
results = g.cmd_fetch(args, m, [dict(name="strix", files=files)], out)
check("file-required", results[0]["reason"] == common.R_SOURCE_MISSING)
check("file-optional", g.worst([results[1]]) == 0 and results[1]["action"] == common.ACT_SKIPPED)
check("file-continues", (dest / later["name"]).is_file())
single = g.cmd_fetch(args, m, [dict(name="strix", files=[optional])], out)
check("optional-only", g.worst(single) == g.EXIT_OK and single[0]["action"] == common.ACT_SKIPPED)
args.src_from = str(root)
args.cfg["slack"] = 0
(root / required["name"]).write_bytes((source / required["name"]).read_bytes() + b"X")
result = installation.install_one(args, dest, "strix", required)
check("zero-slack", result["reason"] == common.R_OVERSIZE and not (dest / required["name"]).exists())
args.src_from = None
args.cfg["fetch"] = "never"
check("optional-disabled", installation.install_one(args, dest, "strix", optional)["action"] == common.ACT_SKIPPED)
args.cfg["fetch"] = "auto"
path = dest / optional["name"]
path.write_bytes(b"bad")
args.src_from = str(root)
damaged = installation.install_one(args, dest, "strix", optional)
check("optional-corrupt", g.worst([damaged]) != g.EXIT_OK and damaged["action"] == common.ACT_FAILED)
path.unlink()
path.mkdir()
check("optional-directory", not installation.installed_entry(dest, "strix", optional)["ok"])
m["sets"] = []
m["devices"] = []
check("empty-manifest", refused(parsing.validate_manifest, m))
sys.exit(bool(failed))
