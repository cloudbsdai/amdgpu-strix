# SPDX-License-Identifier: BSD-2-Clause
"""AMD provider checks: positive and negative. argv: work dir holding gpuprobe/, manifest."""
import os
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
NOMANIFEST = sys.argv[2] == "-"   # the provider as dropped into the shared package: no STRIX_MANIFEST
if not NOMANIFEST:
    os.environ["STRIX_MANIFEST"] = sys.argv[2]
from gpuprobe import registry, providers  # noqa: E402
from gpuprobe.providers import amd  # noqa: E402

fails = 0


def check(cond, msg):
    global fails
    print(("ok - " if cond else "not ok - ") + msg)
    if not cond:
        fails += 1


class Dev(object):
    def __init__(self, vendor, device, driver="none", cls=0x030000):
        self.vendor_id, self.device_id, self.driver = vendor, device, driver
        self.class_code, self.subvendor_id, self.subdevice_id = cls, 0x1234, 0x5678


class Ctx(object):
    arch = "amd64"
    vram_bar_bytes = None


reg = registry.DEFAULT
p = reg.by_name("amd")
if NOMANIFEST:
    # importing must not break the shared package even with no manifest anywhere (the run got here
    # without an ImportError); the provider reports the problem instead of classifying
    check(p is not None and p.problem is not None, "no manifest: amd still registers, with a recorded problem")
    check(reg.by_name("intel") is not None, "no manifest: the other vendors are unaffected")
    d = Dev(0x1002, 0x150E, "amdgpu")
    check(reg.for_device(d) is p and p.classify(d, Ctx()) is None, "no manifest: an AMD device is claimed but not classified")
    m = p.unsupported_message(d, "amdgpu", "gpuprobe")
    check("no AMD manifest" in m and "STRIX_MANIFEST" in m and "1002:150e" in m, "no manifest: the message says no AMD manifest and what to set")
    # a manifest copied beside the provider's data is found
    mf = os.path.join(sys.argv[1], "gpuprobe", "data", "amd", "devices.manifest")
    import shutil
    shutil.copy(sys.argv[6], mf)
    q = amd.AmdProvider()
    check(q.problem is None and q.classify(d, Ctx()) is not None, "a data/amd/devices.manifest copy is found without STRIX_MANIFEST")
    os.unlink(mf)
    # flag table errors are reported, not raised
    for text, what in (("x\tapu\ton\tok\n", "a non-numeric flag index"), ("0\tapu\n", "a short flag row")):
        fd, fp = tempfile.mkstemp(prefix="f", dir=os.environ.get("TMPDIR") or None)
        os.write(fd, text.encode()); os.close(fd)
        try:
            q = amd.AmdProvider(manifest=sys.argv[6], flags=fp)
            check(q.problem is not None and "flag row" in q.problem, what + " is a recorded problem, not a traceback")
        finally:
            os.unlink(fp)
    sys.exit(1 if fails else 0)
check(p is not None and p.vendor_id == 0x1002, "amd registers by name with the AMD vendor ID")
check(reg.by_name("intel") is not None, "the other vendors stay registered beside it")
strix = Dev(0x1002, 0x150E, "amdgpu")
check(reg.for_device(strix) is p, "the factory picks amd for the Strix device")
check(reg.for_device(Dev(0x8086, 0x56A0)) is not p, "an Intel device is not claimed by amd")
check(reg.for_device(Dev(0x1002, 0x150E, cls=0x028000)) is None, "a non-display AMD device is not claimed")
info = p.classify(strix, Ctx())
check(info and info["generation"]["name"] == "strix" and info["expected_driver"] == "amdgpu",
      "classify gives the Strix generation and the amdgpu driver")
check(info["ip"]["graphics"]["major"] == 11 and info["ip"]["graphics"]["minor"] == 5
      and info["ip"]["graphics"]["string"] == "11.5.0", "IP versions are a string plus integers")
check(info["ip"]["display"]["string"] == "3.5.0" and info["ip"]["media"]["string"] == "4.0.5",
      "display and media IP map to the common names")
check(any(f["name"] == "apu" for f in info["flags"]) and all("index" in f for f in info["flags"]),
      "flags are indexed and come from the chip")
check("gc_11_5_0_pfp.bin" in info["firmware"] and info["firmware"]["umsch_mm_4_0_0.bin"]["fatal"] is False
      and info["firmware"]["gc_11_5_0_pfp.bin"]["fatal"] is True,
      "firmware is names only (required or optional), from the manifest")
check(p.classify(Dev(0x1002, 0x7480), Ctx())["generation"]["name"] == "navi33", "Navi 33 test device classifies")
check(p.classify(Dev(0x1002, 0xFFFF), Ctx()) is None, "an unlisted AMD ID is unsupported, not guessed")
check(p.driver_name(Dev(0x1002, 0x150E, "vgapci")) == "none", "vgapci means no GPU driver")
msg = p.unsupported_message(Dev(0x1002, 0xFFFF, "none"), "none", "gpuprobe")
check("1002:ffff" in msg and "not an AMD GPU this package supports" in msg, "unsupported message names the ID")

# negative: registration and manifest errors
try:
    reg.register(amd.AmdProvider())
    check(False, "a second registration of amd is refused")
except registry.RegistryError:
    check(True, "a second registration of amd is refused")


def manifest_error(text, what):
    fd, path = tempfile.mkstemp(prefix="m", dir=os.environ.get("TMPDIR") or None)
    os.write(fd, text.encode())
    os.close(fd)
    try:
        amd.load_manifest(path)
        check(False, what)
    except amd.ManifestError as e:
        check(True, what + " (" + str(e) + ")")
    finally:
        os.unlink(path)


try:
    amd.load_manifest("/nonexistent/devices.manifest")
    check(False, "a missing manifest is refused")
except amd.ManifestError:
    check(True, "a missing manifest is refused")
manifest_error("chip x\n  name X\n", "a chip without an id is refused")
manifest_error("chip x\n  id nonsense\n", "a malformed id is refused")
manifest_error("chip x\n  id 1002:150e\n  ip gc\n", "a malformed ip item is refused")

# the vendor-neutral schema proposal: the AMD document validates, and so does Intel's own sample
import json  # noqa: E402
import subprocess  # noqa: E402
from gpuprobe import pciconf, probe  # noqa: E402

schema, validator, intel_sample = sys.argv[3], sys.argv[4], sys.argv[5]
if os.path.exists(validator):
    text = ("vgapci0@pci0:195:0:0:\tclass=0x030000 rev=0xc1 hdr=0x00 vendor=0x1002 device=0x150e "
            "subvendor=0xf111 subdevice=0x0006\n"
            "    class      = display\n    subclass   = VGA\n"
            "    bar   [10] = type Prefetchable Memory, range 64, base 0x380000000000, size 268435456, enabled\n")
    devs = pciconf.parse(text)
    doc, rc = probe.build_report(devs, p, "amd64", "gpuprobe")
    check(doc["status"] == "ok" and rc == 0, "the probe core builds an ok document for the AMD device")
    fd, path = tempfile.mkstemp(prefix="doc", dir=os.environ.get("TMPDIR") or None)
    os.write(fd, json.dumps(doc).encode())
    os.close(fd)
    r = subprocess.run([sys.executable, "-I", "-B", validator, schema, path], capture_output=True, text=True)
    check(r.returncode == 0, "the AMD document validates against the proposed neutral schema " + r.stdout.strip() + r.stderr.strip())
    # the shared validator subset only enforces additionalProperties: false, so the schema-valued
    # additionalProperties of ip and firmware are checked by validating each entry against its definition
    defs = json.load(open(schema))["$defs"]

    def entry_ok(defname, value):
        sch = {"$schema": "https://json-schema.org/draft/2020-12/schema", "$ref": "#/$defs/" + defname, "$defs": defs}
        open(path, "w").write(json.dumps(value))
        sp = path + ".schema"
        open(sp, "w").write(json.dumps(sch))
        try:
            return subprocess.run([sys.executable, "-I", "-B", validator, sp, path],
                                  capture_output=True, text=True).returncode == 0
        finally:
            os.unlink(sp)

    fwd = doc["devices"][0]["firmware"]
    check(all(entry_ok("firmware_entry", v) for v in fwd.values()), "every AMD firmware entry is a valid firmware_entry")
    check(all(entry_ok("ipversion", v) for v in doc["devices"][0]["ip"].values()), "every AMD ip entry is a valid ipversion")
    check(not entry_ok("firmware_entry", {"fatal": "yes"}), "a malformed firmware entry is refused (negative)")
    check(not entry_ok("ipversion", {"string": "11.5.0"}), "an ip entry without integer parts is refused (negative)")
    r = subprocess.run([sys.executable, "-I", "-B", validator, schema, intel_sample], capture_output=True, text=True)
    check(r.returncode == 0, "the Intel DG2 sample still validates against the proposed schema")
    os.unlink(path)
else:
    check(True, "skipped: the shared validator is not at " + validator)

sys.exit(1 if fails else 0)
