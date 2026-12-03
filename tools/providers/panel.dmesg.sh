# shellcheck shell=sh
# panel provider (real): reads what the kernel says after amdgpu loaded and decides whether
# the panel is lit. Evidence comes from the kernel message buffer, the sysctl tree and the
# backlight device, using the patterns in panel.markers (kind and extended regex per line):
#   attach-ok / attach-fail   the driver registered, or said it could not
#   dc-ok / dc-fail           the display core initialised, or said it could not
#   console                   the console moved onto the amdgpu frame buffer (reported only)
#   connector                 a connector reports "connected" in the sysctl tree
# and the backlight device nodes (backlight(8)): at least one node must exist and report a
# brightness above zero.
# State, printed on the first line:
#   lit      attach and display core ok, a connector connected, and the backlight on
#   dark     something is missing or failed; the lines after it say what
#   unknown  the evidence could not be read (dmesg or sysctl empty or failing, backlight
#            unreadable); never reported as dark. The lines after it say what could not be read
# Unknown is reported when a source cannot be read and no other evidence already shows the panel
# dark (a failure the driver reported, or a missing connector that was read). A connector or
# backlight that appears late is waited for, up to panel_connector_wait
# seconds (tunables.table). The matched lines are kept in the state directory.
# SPDX-License-Identifier: BSD-2-Clause

PANEL_MARKERS=$SHARE/panel.markers
pm_re() { awk -v k="$1" '$1==k { $1=""; sub(/^ +/,""); print }' "$PANEL_MARKERS" | paste -sd'|' -; }
pm_scan() { # pm_scan KIND SOURCE-FILE: the matching lines
	_re=$(pm_re "$1")
	[ -n "$_re" ] || return 1
	grep -E -- "$_re" "$2" 2>/dev/null
}
# pm_dmesg FILE: the kernel messages of this load attempt. PM_DMESG_MARK is the last line the
# buffer held before kldload; only what follows its last occurrence counts, so a failure printed
# by an earlier attempt in the same boot is not read as this one's. A mark that is gone (the
# buffer wrapped) or unset means the whole buffer.
pm_dmesg() {
	dmesg > "$1" 2>/dev/null || return 1
	[ -n "${PM_DMESG_MARK:-}" ] || return 0
	_ln=$(grep -n -F -x -- "$PM_DMESG_MARK" "$1" | tail -n 1 | cut -d: -f1)
	[ -n "$_ln" ] || return 0
	tail -n +"$((_ln + 1))" "$1" > "$1.scoped" && mv -f "$1.scoped" "$1"
}
# The panel evidence must come from the amdgpu instance, not from another GPU in the same machine
# (an NVIDIA dGPU, a virtual display adapter): the unit name is read from amdgpu's own attach line
# ("... for drmn1 on minor 1"), never assumed to be 0, and connectors are matched on that unit; backlight
# nodes named for amdgpu win over other nodes. With no unit in the line, every connector counts and the
# evidence file says so.
pm_unit() { printf '%s\n' "$1" | sed -n 's/.* for \(drm[a-z]*[0-9][0-9]*\) .*/\1/p' | sed -n 1p; }
PM_W=20 PM_CW=30
pm_wait() { # PM_W: seconds to wait for the driver to attach; PM_CW: for a connector and the backlight
	rt_table_ok || die 1 "the tunables table is broken: $TUNE_WHY" "reinstall the package"
	rt_get panel_wait; PM_W=$RT_V
	rt_get panel_connector_wait; PM_CW=$RT_V
}
pm_backlight_dir() { if test_harness && [ -n "${STRIX_BACKLIGHT_DIR:-}" ]; then printf '%s\n' "$STRIX_BACKLIGHT_DIR"; else printf '%s\n' /dev/backlight; fi; }
# pm_backlight: prints "ok NODE BRIGHTNESS", "none" (no node), "zero NODE" (a node reads 0) or
# "unreadable NODE" (a node exists and its brightness cannot be read)
pm_backlight() {
	_bd=$(pm_backlight_dir); _any=; _bad=
	_list="$_bd"/*
	# nodes named for amdgpu win over any other GPU's backlight (a dGPU or virtual adapter may have its own)
	for _n in "$_bd"/amdgpu*; do [ -e "$_n" ] && { _list="$_bd"/amdgpu*; break; }; done
	for _n in $_list; do
		[ -e "$_n" ] || continue
		_any=1
		_o=$(backlight -f "$_n" 2>/dev/null) || { _bad=$_n; continue; }
		_b=$(printf '%s\n' "$_o" | grep -Eo '[0-9]+' | sed -n 1p)
		[ -n "$_b" ] || { _bad=$_n; continue; }
		[ "$_b" -gt 0 ] && { printf 'ok %s %s\n' "${_n##*/}" "$_b"; return 0; }
		_zero=${_n##*/}
	done
	[ -n "$_any" ] || { echo none; return 0; }
	[ -z "${_zero:-}" ] || { echo "zero $_zero"; return 0; }
	echo "unreadable ${_bad##*/}"
}

panel_state() {
	[ -r "$PANEL_MARKERS" ] || die 1 "the panel marker table is missing at $PANEL_MARKERS" "reinstall the package"
	pm_wait; _w=$PM_W; _cw=$PM_CW; _i=0
	_t=$(mktemp -d "${TMPDIR:-/var/tmp}/strix-panel.XXXXXX") || die 1 "cannot create a work directory" "set TMPDIR to a writable directory"
	_unk=
	# phase 1: the driver finishes attaching
	while :; do
		if pm_dmesg "$_t/dmesg" && [ -s "$_t/dmesg" ]; then _unk=; else _unk=1; fi
		[ -z "$_unk" ] || break
		_ao=$(pm_scan attach-ok "$_t/dmesg"); _af=$(pm_scan attach-fail "$_t/dmesg")
		_do=$(pm_scan dc-ok "$_t/dmesg"); _df=$(pm_scan dc-fail "$_t/dmesg")
		if [ -n "$_af" ] || [ -n "$_df" ]; then break; fi
		if [ -n "$_ao" ] && [ -n "$_do" ]; then break; fi
		[ "$_i" -ge "$_w" ] && break
		_i=$((_i + 1)); sleep 1
	done
	if [ -n "$_unk" ]; then
		rm -rf "${_t:?}"
		printf 'unknown\nthe kernel message buffer (dmesg) could not be read or is empty, so nothing can be said about the panel.\n'
		return 0
	fi
	# phase 2: a connector and the backlight can come up after the display core; wait for them
	_i=0; _cn=; _bl=none; _sunk=; _int=0
	_unit=$(pm_unit "$_ao"); _bound=unit-unknown
	while :; do
		if sysctl -a > "$_t/sysctl" 2>/dev/null && [ -s "$_t/sysctl" ]; then
			_sunk=; _src=$_t/sysctl; _bound=unit-unknown
			if [ -n "$_unit" ] && grep -qF -- ".$_unit." "$_t/sysctl"; then grep -F -- ".$_unit." "$_t/sysctl" > "$_t/sysctl.unit"; _src=$_t/sysctl.unit; _bound=$_unit; fi
			_cn=$(pm_scan connector "$_src")
			# an internal panel (eDP, LVDS, DSI) needs a backlight; an external display alone does not
			_int=$(printf '%s\n' "$_cn" | grep -Ec '(eDP|LVDS|DSI)-')
		else _sunk=1; _cn=; fi
		_bl=$(pm_backlight)
		if [ -n "$_af" ] || [ -n "$_df" ] || [ -z "$_ao" ] || [ -z "$_do" ]; then _cw=0; break; fi   # already failed: nothing to wait for
		[ -z "$_sunk" ] && [ -n "$_cn" ] && { [ "$_int" = 0 ] || case $_bl in ok*|unreadable*) break ;; esac; } && { [ "$_int" != 0 ] || break; }
		[ "$_i" -ge "$_cw" ] && break
		_i=$((_i + 1)); sleep 1
	done
	_co=$(pm_scan console "$_t/dmesg")
	# the IP version the device reports is the family key: the display core's own version against the one the
	# table gives this chip's ID (a different DCN means the ID was a first-pass match only)
	_dcnobs=$(printf '%s\n' "$_do" | sed -n 's/.*initialized on DCN \([0-9][0-9.]*\).*/\1/p' | sed -n 1p)
	_dcnexp=$(chip_field "${CHIP:-}" ip 2>/dev/null | tr ' ' '\n' | sed -n 's/^dcn=//p' | sed -n 1p)
	_ipmis=
	if [ -n "$_dcnobs" ] && [ -n "$_dcnexp" ]; then case "$_dcnexp." in "$_dcnobs".*) ;; *) _ipmis=1 ;; esac; fi
	[ "$_int" != 0 ] || [ -z "$_cn" ] || _bl=external-only
	{ printf '%s\n' "$_ao" "$_af" "$_do" "$_df" "$_co" "$_cn"; printf 'bound-to %s\n' "$_bound"; printf 'ip-check dcn observed %s expected %s\n' "${_dcnobs:-none}" "${_dcnexp:-none}"; printf 'backlight %s\n' "$_bl"; } | grep -v '^$' > "$STATE/panel.evidence" 2>/dev/null
	rm -rf "${_t:?}"
	_st=lit
	_why=
	if [ -n "$_af" ]; then _st=dark; _why="$_why the driver reported a failure: $(printf '%s' "$_af" | sed -n 1p);"; fi
	if [ -z "$_ao" ]; then _st=dark; _why="$_why amdgpu never reported that it registered (waited ${_w}s);"; fi
	if [ -n "$_df" ]; then _st=dark; _why="$_why the display core failed: $(printf '%s' "$_df" | sed -n 1p);"; fi
	if [ -z "$_do" ]; then _st=dark; _why="$_why the display core did not report initialising;"; fi
	if [ -n "$_sunk" ]; then
		[ "$_st" = dark ] || _st=unknown
		_why="$_why the sysctl tree could not be read or is empty, so no connector could be checked;"
	elif [ -z "$_cn" ]; then
		_st=dark; _why="$_why no connector reports connected (waited ${_cw}s for one);"
	fi
	if [ -n "$_ipmis" ]; then
		[ "$_st" = dark ] || _st=unknown
		_why="$_why the display core reports DCN $_dcnobs but this package's table expects DCN $_dcnexp for this device ID, so it may be a different chip than the table says;"
	fi
	case $_bl in
	external-only) ;;
	none) _st=dark; _why="$_why no backlight device exists (waited ${_cw}s);" ;;
	zero*) _st=dark; _why="$_why the backlight ${_bl#zero } reads brightness 0;" ;;
	unreadable*) [ "$_st" = dark ] || _st=unknown; _why="$_why the backlight ${_bl#unreadable } cannot be read;" ;;
	esac
	printf '%s\n' "$_st"
	if [ "$_st" = lit ]; then
		printf 'connector: %s\n' "$(printf '%s' "$_cn" | sed -n 1p)"
		if [ "$_bl" = external-only ]; then printf 'backlight: not needed, only an external display is connected\n'; else printf 'backlight: %s brightness %s\n' "$(printf '%s' "$_bl" | cut -d' ' -f2)" "$(printf '%s' "$_bl" | cut -d' ' -f3)"; fi
		[ -z "$_co" ] || printf 'console: %s\n' "$(printf '%s' "$_co" | sed -n 1p)"
	else
		printf '%s\n' "${_why# }"
	fi
	return 0
}
