#!/bin/sh
PATH=$PATH:/sbin:/usr/sbin
# Synthetic stand-ins for the Strix firmware files. They are NOT firmware: the
# real blobs are never committed or packaged; they are fetched and hash-checked
# at install. This tool writes the stand-ins and the manifest lines for them.
#   mkfw.sh files DIR     write the stand-in files
#   mkfw.sh manifest      print the manifest "file" lines
# Name lists: required then optional (docs/plan.md section 3).
# set strix: Radeon 890M (Strix Point); set navi33: Radeon RX 7600. Names follow docs/plan.md section 3
# (strix) and the RX 7600 build notes (navi33); both are stand-ins here.
REQ_strix="psp_14_0_0_toc psp_14_0_0_ta gc_11_5_0_pfp gc_11_5_0_me gc_11_5_0_mec gc_11_5_0_rlc gc_11_5_0_imu gc_11_5_0_mes_2 gc_11_5_0_mes1 sdma_6_1_0 vcn_4_0_5 vpe_6_1_0 dcn_3_5_dmcub"
OPT_strix="isp_4_1_1 umsch_mm_4_0_0"
REQ_navi33="psp_13_0_7_sos psp_13_0_7_ta smu_13_0_7 gc_11_0_2_pfp gc_11_0_2_me gc_11_0_2_mec gc_11_0_2_rlc gc_11_0_2_imu gc_11_0_2_mes_2 gc_11_0_2_mes1 sdma_6_0_2 vcn_4_0_4 dcn_3_2_1_dmcub"
OPT_navi33=""
# Reuse the generated list so the mock cannot drift from the Navi 44 set.
here=$(cd "$(dirname "$0")" && pwd)
REQ_navi44=$(awk '$1 == "file" && $2 == "navi44" { sub(/\.bin$/, "", $3); print $3 }' "$here/../firmware/devices.manifest")
OPT_navi44=""
SETS="strix navi33 navi44"
body() { printf 'STAND-IN, NOT FIRMWARE: %s\n' "$1"; i=0; while [ $i -lt 20 ]; do printf '%s %s\n' "$1" "$i"; i=$((i+1)); done; }
sha() { if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"; else sha256sum "$1" | cut -d' ' -f1; fi; }
case ${1:-} in
-h|--help) echo "usage: mkfw.sh files DIR | manifest   (synthetic stand-ins, not firmware)"; exit 0 ;;
files) mkdir -p "$2"; for set in $SETS; do eval "L=\"\$REQ_$set \$OPT_$set\""; for n in $L; do body "$n.bin" > "$2/$n.bin"; done; done ;;
manifest)
	t=$(mktemp -d "${TMPDIR:-/var/tmp}/mkfw.XXXXXX") || exit 1
	for set in $SETS; do
		for k in file optional; do
			if [ $k = file ]; then eval "L=\$REQ_$set"; else eval "L=\$OPT_$set"; fi
			for n in $L; do body "$n.bin" > "$t/f"; echo "$k $set $n.bin $(wc -c < "$t/f" | tr -d ' ') $(sha "$t/f")"; done
		done
	done
	rm -rf "$t" ;;
*) echo "usage: mkfw.sh files DIR | manifest" >&2; exit 2 ;;
esac
