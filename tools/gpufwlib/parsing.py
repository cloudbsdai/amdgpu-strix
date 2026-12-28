# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
import errno
import json
import os
import re
import stat
from .common import (
    CONFIG_LINE_RE, DOCUMENT_LIMIT, EXIT_FAILED, EXIT_UNAVAILABLE, EXIT_USAGE,
    FIXED_MANIFEST_DIR, Fail, ID_RE, KIND_RANGE, KNOBS, KNOB_ORDER, MANIFEST_SUBDIR,
    MANIFEST_SUFFIX, NAME_RE, NUMBER_RE, PROVIDER_RE, R_BAD_CONFIG, R_BAD_MANIFEST,
    R_FETCH_FAILED, R_NO_MANIFEST, R_NO_SET, SCHEMA, SET_RE, SHA_RE, delegated, version_obj,
)


def read_document(path):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise OSError(errno.EINVAL, "expected a regular file")
        if info.st_size <= DOCUMENT_LIMIT:
            data = stream.read(DOCUMENT_LIMIT + 1)
            if len(data) <= DOCUMENT_LIMIT:
                return data
        raise OSError(errno.EFBIG, "input exceeds %d bytes" % DOCUMENT_LIMIT)


def bad_config(path, why):
    return Fail(EXIT_FAILED, R_BAD_CONFIG, "%s: %s" % (path, why))


def check_knob(path, name, text):
    """The typed value of one knob, or Fail naming the knob and what it accepts."""
    kind, accepted, _ = KNOBS[name]
    if kind == KIND_RANGE:
        lo, hi = accepted
        if not NUMBER_RE.match(text) or not lo <= int(text) <= hi:
            raise bad_config(path, "%s is '%s'; it must be a whole number from %d to %d" % (name, text, lo, hi))
        return int(text)
    if text not in accepted:
        raise bad_config(path, "%s is '%s'; it must be one of: %s" % (name, text, " ".join(accepted)))
    return text


def read_config(path):
    """The one reader of gpufw.conf: every knob, from the file or its default. A file that is
    absent means the defaults; one that cannot be read or has a bad line or value is refused."""
    cfg = {k: KNOBS[k][2] for k in KNOB_ORDER}
    try:
        raw = read_document(path)
    except FileNotFoundError:
        if os.path.lexists(path):
            raise bad_config(path, "cannot read the config file: dangling link")
        return cfg
    except OSError as e:
        raise bad_config(path, "cannot read the config file: %s" % e.strerror)
    try:
        lines = raw.decode("utf-8").splitlines()
    except UnicodeDecodeError:
        raise bad_config(path, "the config file is not text")
    return parse_config(path, lines, cfg)


def parse_config(path, lines, cfg):
    seen = set()
    for n, ln in enumerate(lines, 1):
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        m = CONFIG_LINE_RE.match(ln)
        if not m:
            raise bad_config(path, "line %d is not name=value" % n)
        name, text = m.group(1), m.group(3) if m.group(3) is not None else m.group(2)
        if name not in KNOBS:
            raise bad_config(path, "line %d: no knob named %s (the knobs are: %s)" % (n, name, " ".join(KNOB_ORDER)))
        if name in seen:
            raise bad_config(path, "line %d: %s is set twice" % (n, name))
        seen.add(name)
        cfg[name] = check_knob(path, name, text)
    return cfg


# ---- the manifest ---------------------------------------------------------------------
def bad_manifest(why):
    return Fail(EXIT_FAILED, R_BAD_MANIFEST, why)


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def check_version(v, where):
    if not isinstance(v, dict) or not isinstance(v.get("string"), str):
        raise bad_manifest("%s must be an object with a string and integer major, minor, patch" % where)
    for k in ("major", "minor", "patch"):
        if not is_int(v.get(k)) or v[k] < 0:
            raise bad_manifest("%s.%s must be a non-negative integer" % (where, k))


def manifest_dir(is_delegated, tool_path):
    """The directory of provider manifests: the fixed installed one for a delegated root run, else the one beside the tool."""
    beside = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(tool_path))), MANIFEST_SUBDIR)
    return beside if not is_delegated and os.path.isdir(beside) else FIXED_MANIFEST_DIR


def provider_manifests(directory):
    """{provider: path} of the manifests in the directory."""
    try:
        names = sorted(n for n in os.listdir(directory) if n.endswith(MANIFEST_SUFFIX) and PROVIDER_RE.match(n[:-len(MANIFEST_SUFFIX)]))
    except OSError as e:
        raise Fail(EXIT_UNAVAILABLE, R_NO_MANIFEST, "cannot read the manifest directory %s: %s (use --manifest FILE, or reinstall the package)" % (directory, e.strerror))
    return {n[:-len(MANIFEST_SUFFIX)]: os.path.join(directory, n) for n in names}


def device_manifest(device, found):
    listing = [name for name, path in found.items() if any(d["id"] == device for d in load_manifest(path)["devices"])]
    if len(listing) > 1:
        raise Fail(EXIT_USAGE, "", "device %s is listed by more than one provider (%s): name one with --provider" % (device, " ".join(listing)))
    if listing:
        return found[listing[0]]
    raise Fail(EXIT_USAGE, R_NO_SET, "no firmware set for device %s in any provider (%s)" % (device, " ".join(found)))


def resolve_manifest(args, tool_path):
    """The manifest this command uses: --manifest, else the provider named, else the provider whose manifest lists
    the device of --id, else the only provider there is."""
    if args.manifest:
        return args.manifest
    directory = args.manifests or manifest_dir(delegated(), os.path.abspath(tool_path))
    found = provider_manifests(directory)
    if args.provider:
        if not PROVIDER_RE.match(args.provider):
            raise Fail(EXIT_USAGE, "", "--provider must be a plain name (got %s)" % args.provider)
        if args.provider not in found:
            raise Fail(EXIT_UNAVAILABLE, R_NO_MANIFEST, "no provider named %s in %s (it has: %s)" % (args.provider, directory, " ".join(found) or "none"))
        return found[args.provider]
    if found and args.id and ID_RE.match(args.id):
        return device_manifest(args.id, found)
    if len(found) == 1:
        return next(iter(found.values()))
    if not found:
        raise Fail(EXIT_UNAVAILABLE, R_NO_MANIFEST, "no manifest in %s (use --manifest FILE, or reinstall the package)" % directory)
    raise Fail(EXIT_USAGE, "", "several providers (%s): name one with --provider, or a device with --id" % " ".join(found))


def load_manifest(path):
    try:
        raw = read_document(path)
    except OSError as e:
        raise Fail(EXIT_UNAVAILABLE, R_NO_MANIFEST,
                   "cannot read manifest %s: %s (use --manifest FILE or set GPUFW_MANIFEST, or reinstall the package)" % (path, e.strerror))
    try:
        m = json.loads(raw.decode("utf-8"))
    except ValueError as e:
        raise bad_manifest("%s is not JSON: %s" % (path, e))
    validate_manifest(m)
    return m


def validate_manifest(m):
    if not isinstance(m, dict):
        raise bad_manifest("the manifest must be a JSON object")
    if m.get("schema") != SCHEMA or not is_int(m.get("schema")):
        raise bad_manifest("schema is %r; this tool reads schema %d" % (m.get("schema"), SCHEMA))
    for k in ("vendor", "package", "revision", "install_dir"):
        if not isinstance(m.get(k), str) or not m[k]:
            raise bad_manifest("%s must be a non-empty string" % k)
    check_version(m.get("version"), "version")
    if not NAME_RE.match(m["install_dir"]) or ".." in m["install_dir"]:
        raise bad_manifest("install_dir '%s' must be one plain directory name" % m["install_dir"])
    if not isinstance(m.get("sets"), list) or not isinstance(m.get("devices"), list):
        raise bad_manifest("sets and devices must be lists")
    validate_devices(m["devices"], validate_sets(m["sets"]))


def validate_sets(sets):
    if not sets:
        raise bad_manifest("the manifest has no sets")
    names = {}
    hashes = {}
    for s in sets:
        if not isinstance(s, dict) or not isinstance(s.get("name"), str) or not SET_RE.match(s["name"]):
            raise bad_manifest("a set needs a name of lower case letters, digits, _ and -")
        if s["name"] in names:
            raise bad_manifest("set %s appears twice" % s["name"])
        names[s["name"]] = s
        if not isinstance(s.get("files"), list) or not s["files"]:
            raise bad_manifest("set %s has no files" % s["name"])
        seen = set()
        for f in s["files"]:
            check_file(s["name"], f, seen)
            if hashes.setdefault(f["name"], f["sha256"]) != f["sha256"]:
                raise bad_manifest("file %s has conflicting hashes across sets" % f["name"])
    return names


def validate_devices(devices, names):
    assigned = {}
    for d in devices:
        if not isinstance(d, dict) or not isinstance(d.get("id"), str) or not ID_RE.match(d["id"]):
            raise bad_manifest("a device id must be vendor:device in lower case hex (got %r)" % (d.get("id") if isinstance(d, dict) else d))
        if not isinstance(d.get("set"), str) or d["set"] not in names:
            raise bad_manifest("device %s names set %r, which the manifest does not have" % (d["id"], d.get("set")))
        if assigned.setdefault(d["id"], d["set"]) != d["set"]:
            raise bad_manifest("device %s belongs to multiple sets" % d["id"])


def check_file(setname, f, seen):
    if not isinstance(f, dict):
        raise bad_manifest("set %s: a file entry must be an object" % setname)
    name = f.get("name")
    if not isinstance(name, str) or not NAME_RE.match(name) or ".." in name:
        raise bad_manifest("set %s: file name %r must be a plain file name (no slash, no ..)" % (setname, name))
    if name in seen:
        raise bad_manifest("set %s: file %s appears twice" % (setname, name))
    seen.add(name)
    url = f.get("url")
    if not isinstance(url, str) or not re.match(r"^(https|file)://", url):
        raise bad_manifest("%s: url must start with https:// or file:// (got %r)" % (name, url))
    if not is_int(f.get("size")) or f["size"] < 1:
        raise bad_manifest("%s: size must be a positive integer" % name)
    if not isinstance(f.get("sha256"), str) or not SHA_RE.match(f["sha256"]):
        raise bad_manifest("%s: sha256 must be 64 lower case hex characters" % name)
    if not isinstance(f.get("optional"), bool):
        raise bad_manifest("%s: optional must be true or false" % name)


def select(m, args):
    """The sets the command works on: --set, the set of --id, or every set."""
    if args.set and args.id:
        raise Fail(EXIT_USAGE, "", "give --set or --id, not both")
    by_name = {s["name"]: s for s in m["sets"]}
    if args.set:
        if args.set not in by_name:
            raise Fail(EXIT_USAGE, "", "no set named %s (the manifest has: %s)" % (args.set, " ".join(sorted(by_name))))
        return [by_name[args.set]]
    if args.id:
        if not ID_RE.match(args.id):
            raise Fail(EXIT_USAGE, "", "--id must be vendor:device in lower case hex, such as abcd:0123 (got %s)" % args.id)
        for d in m["devices"]:
            if d["id"] == args.id:
                return [by_name[d["set"]]]
        raise Fail(EXIT_USAGE, R_NO_SET, "no firmware set for device %s (gpufw list shows the sets and files it knows)" % args.id)
    return list(m["sets"])


# ---- convert: this repo's line manifest becomes a gpufw manifest -----------------------
def add_pin(files, words, path):
    if len(words) != 5:
        raise bad_manifest("%s: %s requires set, name, size and sha256" % (path, words[0]))
    kind, group, name, size, digest = words
    if not re.fullmatch(r"\d+", size, re.ASCII):
        raise bad_manifest("%s: the size of %s is not a number: %s" % (path, name, size))
    try:
        count = int(size)
    except ValueError:
        raise bad_manifest("%s: the size of %s is too long" % (path, name))
    files.setdefault(group, []).append({"name": name, "size": count, "sha256": digest, "optional": kind == "optional"})


def chip_field(chip, words):
    if words[0] == "name":
        chip["title"] = " ".join(words[1:])
    elif words[0] == "id" and len(words) == 2:
        chip["ids"].append(words[1].lower())
    elif words[0] == "fwset" and len(words) == 2:
        chip["set"] = words[1]


def records(lines):
    for line in lines:
        words = line.split()
        if words and not words[0].startswith("#"):
            yield words


def line_records(path, lines):
    revision, template, files, chips = "", "", {}, []
    for w in records(lines):
        if w[0] == "revision" and len(w) == 2:
            revision = w[1]
        elif w[:2] == ["fwsource", "url"] and len(w) >= 3:
            template = w[2]
        elif w[0] == "chip":
            chips.append({"title": "", "ids": [], "set": ""})
        elif w[0] in ("file", "optional"):
            add_pin(files, w, path)
        elif chips:
            chip_field(chips[-1], w)
    return revision, template, files, chips


def convert(path, version, vendor, package, install_dir):
    try:
        lines = read_document(path).decode("utf-8").splitlines()
    except UnicodeDecodeError:
        raise bad_manifest("%s is not UTF-8" % path)
    except OSError as e:
        raise Fail(EXIT_UNAVAILABLE, R_FETCH_FAILED, "cannot read %s: %s" % (path, e.strerror))
    revision, template, files, chips = line_records(path, lines)
    if not revision or "@COMMIT@" not in template or "@NAME@" not in template or not files:
        raise bad_manifest("%s lacks a revision, an fwsource url with @COMMIT@ and @NAME@, or file lines" % path)
    sets = []
    for setname in sorted(files):
        fl = []
        for f in files[setname]:
            f = dict(f)
            f["url"] = template.replace("@COMMIT@", revision).replace("@NAME@", f["name"])
            fl.append(f)
        sets.append({"name": setname, "files": fl})
    devices = [{"id": i, "name": c["title"], "set": c["set"]} for c in chips if c["set"] for i in c["ids"]]
    m = {"schema": SCHEMA, "vendor": vendor, "package": package, "version": version_obj(version), "revision": revision,
         "install_dir": install_dir, "sets": sets, "devices": devices}
    validate_manifest(m)
    return m
