# shellcheck shell=sh
# pci provider: a saved pciconf -l / -lv output named by STRIX_PCI_FILE.
pci_list() {
	[ -r "${STRIX_PCI_FILE:-}" ] || die 2 "STRIX_PCI_FILE is not a readable file" "point it at saved pciconf -lv output"
	sed -n 's/.*class=0x\([0-9a-f]*\).*vendor=0x\([0-9a-f]*\) device=0x\([0-9a-f]*\).*/\2 \3 \1/p' "$STRIX_PCI_FILE"
}
