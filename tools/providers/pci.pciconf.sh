# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# pci provider: the live bus. pci_list prints "VENDOR DEVICE CLASS SUBVENDOR SUBDEVICE" (lowercase
# hex, no 0x; the subsystem is 0000 0000 when pciconf shows none) for every device; the gate resolves the GPU from this each time.
pci_list() {
	pciconf -l 2>/dev/null | sed -n -e 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\) subvendor=0x\([0-9a-f]*\) subdevice=0x\([0-9a-f]*\).*/\2 \3 \1 \4 \5/p' -e 't' -e 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\).*/\2 \3 \1 0000 0000/p'
}
