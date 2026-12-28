# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# validate.py SCHEMA JSONFILE: a small JSON Schema subset check (type, required,
# properties, enum, const, items, $ref to #/$defs). Run with python3 -I.
import json, sys
schema = json.load(open(sys.argv[1])); doc = json.load(open(sys.argv[2]))
defs = schema.get("$defs", {})
T = {"object": dict, "string": str, "boolean": bool, "array": list}
def check_enum(s, v, path):
    if "enum" in s and v not in s["enum"]:
        raise SystemExit("%s: unexpected value %r" % (path, v))

def chk(s, v, path):
    if "$ref" in s: s = defs[s["$ref"].split("/")[-1]]
    check_enum(s, v, path)
    if "const" in s and v != s["const"]: raise SystemExit("%s: not %r" % (path, s["const"]))
    t = s.get("type")
    if t == "integer":
        if type(v) is not int: raise SystemExit("%s: not an integer" % path)
    elif t and not isinstance(v, T[t]) or (t != "boolean" and isinstance(v, bool) and t in ("string", "object")):
        raise SystemExit("%s: not a %s" % (path, t))
    if t == "object":
        for r in s.get("required", []):
            if r not in v: raise SystemExit("%s: missing %s" % (path, r))
        for k, sub in s.get("properties", {}).items():
            if k in v: chk(sub, v[k], path + "." + k)
    if t == "array":
        for n, x in enumerate(v): chk(s.get("items", {}), x, "%s[%d]" % (path, n))
chk(schema, doc, "$")
print("valid")
