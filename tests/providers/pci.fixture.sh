# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# shellcheck shell=sh
# pci provider: a saved pciconf -l / -lv output named by STRIX_PCI_FILE.
pci_list() {
	[ -r "${STRIX_PCI_FILE:-}" ] || die 2 "STRIX_PCI_FILE is not a readable file" "point it at saved pciconf -lv output"
	sed -n -e 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\) subvendor=0x\([0-9a-f]*\) subdevice=0x\([0-9a-f]*\).*/\2 \3 \1 \4 \5/p' -e 't' -e 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\).*/\2 \3 \1 0000 0000/p' "$STRIX_PCI_FILE"
}
