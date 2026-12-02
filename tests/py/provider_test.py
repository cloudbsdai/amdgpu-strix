# SPDX-License-Identifier: BSD-2-Clause
"""AMD provider checks: positive and negative. argv: work dir holding gpuprobe/, manifest."""
import os
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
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
check("gc_11_5_0_pfp.bin" in info["firmware"] and info["firmware"]["isp_4_1_1.bin"]["fatal"] is False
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

sys.exit(1 if fails else 0)
