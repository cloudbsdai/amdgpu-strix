# SPDX-License-Identifier: BSD-2-Clause
"""AMD provider: registers with the GPU provider registry like any other vendor.

Device IDs, IP versions, flags and firmware sets are data (firmware/devices.manifest
of this package; the flag index is data/amd/flags.tsv). Nothing here names a PCI
address. Drop this module into the shared gpuprobe package next to intel.py and add
one import line to providers/__init__.py; the registry needs nothing else."""
import os

from ..registry import DEFAULT, Provider
from ..version import version_object

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLAGS = os.path.join(HERE, "data", "amd", "flags.tsv")
# Where the manifest is looked for, first hit wins: STRIX_MANIFEST, a copy beside the provider's data
# (data/amd/devices.manifest, for a provider that moved into the shared package), then this
# package's own firmware/devices.manifest (the provider still in this repository).
MANIFEST_CANDIDATES = (
    os.path.join(HERE, "data", "amd", "devices.manifest"),
    os.path.join(os.path.dirname(os.path.dirname(HERE)), "firmware", "devices.manifest"),
)
# manifest IP block -> the probe document's common names; other blocks keep their own name
IP_NAMES = {"gc": "graphics", "vcn": "media", "dcn": "display"}
ISSUES_URL = "https://github.com/cloudbsdai/amdgpu-strix/issues"


class ManifestError(Exception):
    pass


def _flag_table(path=FLAGS):
    table = []
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if line and not line.startswith("#"):
                r = line.split("\t")
                if len(r) < 3:
                    raise ManifestError("flag row needs index, name and state: %r" % line)
                if not r[0].isdigit():
                    raise ManifestError("flag row has a bad index %r (want an integer): %r" % (r[0], line))
                table.append({"index": int(r[0]), "name": r[1], "state": r[2],
                              "reason": r[3] if len(r) > 3 and r[3] else None})
    return table


def _chip_line(cur, key, rest, path, n):
    """Apply one indented chip line to the chip being read."""
    if key == "id":
        try:
            ven, dev = rest.split(":")
            cur["ids"].append((int(ven, 16), int(dev, 16)))
        except ValueError:
            raise ManifestError("%s:%d: bad id %r (want VVVV:DDDD)" % (path, n, rest))
    elif key == "name":
        cur["marketing"] = rest
    elif key in ("target", "fwset"):
        cur[key] = rest.strip()
    elif key == "flags":
        cur["flags"] = rest.split()
    elif key == "ip":
        for kv in rest.split():
            if "=" not in kv:
                raise ManifestError("%s:%d: bad ip item %r" % (path, n, kv))
            k, v = kv.split("=", 1)
            cur["ip"][k] = v


def _top_line(w, chips, files):
    """Apply one unindented line; return the chip it opens, else None."""
    if w[0] == "chip":
        cur = {"name": w[1], "ids": [], "flags": [], "ip": {}, "fwset": None,
               "marketing": w[1], "target": None}
        chips.append(cur)
        return cur
    if w[0] in ("file", "optional") and len(w) == 5:
        files.setdefault(w[1], []).append((w[2], w[0] == "file"))
    return None


def load_manifest(path):
    """Parse the chips and firmware sets of devices.manifest. Raises ManifestError
    for a missing file or a chip without an ID; never guesses."""
    try:
        f = open(path)
    except (IOError, OSError) as e:
        raise ManifestError("cannot read %s: %s" % (path, e.strerror or e))
    chips, files, cur = [], {}, None
    with f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            w = line.split()
            if line[0] not in " \t":
                cur = _top_line(w, chips, files)
            elif cur is not None:
                _chip_line(cur, w[0], line.split(None, 1)[1] if len(w) > 1 else "", path, n)
    for c in chips:
        if not c["ids"]:
            raise ManifestError("chip %s has no id line" % c["name"])
    return chips, files


def find_manifest():
    """The manifest path: STRIX_MANIFEST, else the first candidate that exists, else the last
    candidate (so the error names a real place)."""
    env = os.environ.get("STRIX_MANIFEST")
    if env:
        return env
    for c in MANIFEST_CANDIDATES:
        if os.path.exists(c):
            return c
    return MANIFEST_CANDIDATES[-1]


class AmdProvider(Provider):
    name = "amd"
    label = "AMD"
    issues_url = ISSUES_URL
    vendor_id = 0x1002
    display_classes = (0x03,)
    driver_aliases = {"amdgpu": "amdgpu", "radeon": "radeon", "drmn": "amdgpu"}

    def __init__(self, manifest=None, flags=None):
        # Importing the provider must never break the package it is dropped into: a manifest or flag
        # table that cannot be read leaves a registered provider with no chips and a reason, and
        # every AMD device is then reported unsupported with that reason.
        self.problem = None
        self.chips, self.fwfiles, self.flags = [], {}, []
        try:
            self.chips, self.fwfiles = load_manifest(manifest or find_manifest())
            self.flags = _flag_table(flags or FLAGS)
        except (ManifestError, IOError, OSError) as e:
            self.chips, self.fwfiles, self.flags = [], {}, []
            self.problem = str(e)

    def _chip(self, dev):
        for c in self.chips:
            if (dev.vendor_id, dev.device_id) in c["ids"]:
                return c
        return None

    def _flags(self, chip):
        out = []
        for f in self.flags:
            if f["name"] in chip["flags"]:
                out.append({"index": f["index"], "name": f["name"], "state": f["state"],
                            "reason": f["reason"]})
        return out

    def classify(self, dev, ctx):
        chip = self._chip(dev)
        if chip is None:
            return None
        ip = {}
        for k, v in chip["ip"].items():
            ip[IP_NAMES.get(k, k)] = dict(version_object(v), verified=False)
        fw = {}
        for fname, required in self.fwfiles.get(chip["fwset"], []):
            fw[fname] = {"directory": "amdgpu", "fatal": required}
        return {
            "generation": {"name": chip["name"], "variant": chip["name"],
                           "marketing": chip["marketing"], "family": "amdgpu"},
            "expected_driver": "amdgpu",
            "board": {"subsystem": "%04x:%04x" % (dev.subvendor_id, dev.subdevice_id),
                      "decorator": None},
            "ip": ip,
            "firmware": fw,
            "flags": self._flags(chip),
        }

    def unsupported_message(self, dev, driver, prog):
        if self.problem:
            return ("%s: no AMD manifest: %s. %04x:%04x cannot be classified until the manifest "
                    "is found (set STRIX_MANIFEST to firmware/devices.manifest, or copy it to "
                    "data/amd/devices.manifest). Attached driver: %s."
                    % (prog, self.problem, dev.vendor_id, dev.device_id, driver))
        return ("%s: %04x:%04x is not an AMD GPU this package supports (Strix Point, Navi 33). "
                "Attached driver: %s. If this is an AMD card, run '%s record --output amd-probe-sample.txt' "
                "and attach the file to the issues at %s."
                % (prog, dev.vendor_id, dev.device_id, driver, prog, ISSUES_URL))


DEFAULT.register(AmdProvider())
