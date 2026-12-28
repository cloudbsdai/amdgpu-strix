# SPDX-License-Identifier: BSD-2-Clause
# Exercise every file reason through the CLI, including the disabled-fetch path.
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

root, fixture = map(Path, sys.argv[1:3])
mode = sys.argv[3]
tool = root / "tools/gpufw"
python = [sys.executable, "-I", "-B"]
kind = "event" if mode == "jsonl" else "result"
schema = root / "schema" / f"gpufw-{kind}-1.schema.json"
validator = root / "tests/py/validate.py"
fetcher = root / "tests/providers/gpufw-fetch.fake.sh"
# These command errors have no per-file entry.
command_errors = {"R_BAD_MANIFEST", "R_NO_MANIFEST", "R_BAD_CONFIG", "R_NO_SET", "R_LOCKED", "R_SYMLINK"}
expected = {value for key, value in runpy.run_path(str(tool.parent / "gpufwlib" / "common.py")).items()
            if key.startswith("R_") and key not in command_errors}


def exercise(work, case):
    source = work / "src"
    source.mkdir()
    first = "gc_a.bin"
    data = (fixture / "src" / first).read_bytes()
    variants = {"truncated": data[:-1], "oversize": data + b"x", "bad-sha256": bytes(len(data))}
    (source / first).write_bytes(variants.get(case, data))
    # Leave gc_b and opt_c absent to exercise required and optional source misses.
    dest = work / "boot"
    if case == "write-failed":
        (dest / "amdgpu" / first).mkdir(parents=True)
    config = work / "gpufw.conf"
    config.write_text("fetch=never\n" if case == "fetch-disabled" else "")
    env = dict(os.environ, FAKE_SRC=str(source), FAKE_NET_DOWN="1" if case == "fetch-failed" else "")
    cmd = [tool, "--manifest", fixture / "manifest.json", "--root", dest,
                    "--config", config, "--fetcher", fetcher, "--set", "strix", "--" + mode,
                    "verify" if case == "missing" else "fetch"]
    output = subprocess.run(cmd, env=env, capture_output=True, text=True)
    docs = output.stdout.splitlines() if mode == "jsonl" else [output.stdout]
    reasons = set()
    for doc in docs:
        path = work / "output.json"
        path.write_text(doc)
        subprocess.run(python + [validator, schema, path], check=True, stdout=subprocess.DEVNULL)
        obj = json.loads(doc)
        reasons.update(f["reason"] for f in obj.get("files", [obj]) if "reason" in f)
    return reasons


seen = set()
for case in ("placed", "missing", "fetch-failed", "write-failed", "bad-sha256", "truncated", "oversize", "fetch-disabled"):
    with tempfile.TemporaryDirectory(dir=fixture) as directory:
        seen.update(exercise(Path(directory), case))
if seen != expected:
    sys.exit(f"file reasons missing {expected - seen}, unexpected {seen - expected}")
