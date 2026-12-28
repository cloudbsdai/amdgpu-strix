# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
import json
import sys
from .common import (
    ACT_BAD, ACT_FAILED, ACT_MISSING, ACT_PRESENT, EXIT_OK, KIND_RANGE, KNOBS, KNOB_ORDER,
    R_NONE, SCHEMA, TEXT_NOT_TRIED, TOOL, TRIED_KEY, VERSION, version_obj,
)


def cmd_config(args, cfg, out):
    """List every knob with its value, default and what it accepts."""
    knobs = []
    for name in KNOB_ORDER:
        kind, accepted, default = KNOBS[name]
        k = {"name": name, "kind": kind, "default": default, "value": cfg[name]}
        if kind == KIND_RANGE:
            k["min"], k["max"] = accepted
        else:
            k["accepted"] = list(accepted)
        knobs.append(k)
    if out.mode == "text":
        print("%-8s %-10s %-10s %s" % ("KNOB", "VALUE", "DEFAULT", "ACCEPTS"))
        for k in knobs:
            acc = "a whole number from %d to %d" % (k["min"], k["max"]) if k["kind"] == KIND_RANGE else " ".join(k["accepted"])
            print("%-8s %-10s %-10s %s" % (k["name"], k["value"], k["default"], acc))
    else:
        doc = {"schema": SCHEMA, "tool": {"name": TOOL, "version": version_obj(VERSION)}, "command": "config",
               "config": args.config, "knobs": knobs}
        print(json.dumps(doc, indent=1, sort_keys=True) if out.mode == "json" else json.dumps(dict(doc, event="config"), sort_keys=True))


# ---- results --------------------------------------------------------------------------
def entry(setname, f, action, reason=R_NONE):
    return {"set": setname, "name": f["name"], "action": action, "ok": action not in (ACT_FAILED, ACT_BAD, ACT_MISSING),
            "reason": reason, "size": f["size"], "sha256": f["sha256"]}


class Output:
    def __init__(self, mode):
        self.mode = mode  # "text", "json", "jsonl"

    def file(self, e):
        if self.mode == "jsonl":
            ev = dict(e)
            ev.update({"schema": SCHEMA, "event": "file"})
            print(json.dumps(ev, sort_keys=True))
            sys.stdout.flush()
        elif self.mode == "text":
            suffix = ""
            if e["reason"]:
                reason = TEXT_NOT_TRIED if e.get(TRIED_KEY) is False else e["reason"]
                suffix = " (%s)" % reason
            print("%s: %s%s" % (e["action"], e["name"], suffix))
        if not e["ok"] and self.mode != "text":
            sys.stderr.write("%s: %s: %s\n" % (TOOL, e["name"], TEXT_NOT_TRIED if e.get(TRIED_KEY) is False else e["reason"] or e["action"]))

    def done(self, result):
        if self.mode == "json":
            print(json.dumps(result, indent=1, sort_keys=True))
        elif self.mode == "jsonl":
            ev = {k: v for k, v in result.items() if k != "files"}
            ev.update({"schema": SCHEMA, "event": "summary"})
            print(json.dumps(ev, sort_keys=True))
        elif result["command"] in ("list", "status"):
            say_installed(result["files"], result["command"])
        else:
            c = result["counts"]
            print("%s: %d file(s), %d ok, %d failed" % (result["command"], c["total"], c["ok"], c["failed"]))


def make_result(cmd, dry, root, m, files, status, error=""):
    ok = sum(1 for f in files if f["ok"])
    r = {"schema": SCHEMA, "tool": {"name": TOOL, "version": version_obj(VERSION)}, "command": cmd, "dry_run": dry,
         "ok": status == EXIT_OK, "exit": status, "root": root,
         "install_dir": m["install_dir"] if m else "", "revision": m["revision"] if m else "",
         "files": files, "counts": {"total": len(files), "ok": ok, "failed": len(files) - ok}}
    if error:
        r["error"] = error
    return r


def say_installed(files, command):
    """The people's summary of list and status: how many files are in place, and what to do next."""
    have = sum(1 for e in files if e["action"] == ACT_PRESENT)
    need = [e for e in files if e["action"] in (ACT_MISSING, ACT_BAD)]
    print("%d of %d files installed" % (have, len(files)))
    if command == "status":
        for e in need:
            print("%s: %s" % (e["name"], "corrupt (hash differs)" if e["action"] == ACT_BAD else "not installed"))
        print("next: run 'doas gpufw fetch' to place the missing files" if need else "nothing to do: every required file matches its pin")
