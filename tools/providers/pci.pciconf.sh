# shellcheck shell=sh
# pci provider: the live bus. pci_list prints "VENDOR DEVICE CLASS" (lowercase
# hex, no 0x) for every device; the gate resolves the GPU from this each time.
pci_list() {
	pciconf -l 2>/dev/null | sed -n 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\).*/\2 \3 \1/p'
}
