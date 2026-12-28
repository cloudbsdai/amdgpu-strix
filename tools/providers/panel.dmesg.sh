# shellcheck shell=sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 REVYTECH, Inc.
# panel provider (real): reads what the kernel says after amdgpu loaded and decides whether
# the panel is lit. Evidence comes from the kernel message buffer, the sysctl tree and the
# backlight device, using the patterns in panel.markers (kind and extended regex per line):
#   attach-ok / attach-fail   the driver registered, or said it could not
#   dc-ok / dc-fail           the display core initialised, or said it could not
#   console                   the console moved onto a frame buffer (reported only)
#   modeset                   amdgpu's own frame buffer is up with a mode (names amdgpu; another
#                             driver's console takeover is not evidence for amdgpu's connector)
#   connector-line            one connector's status in the sysctl tree, as two groups: the name and the status
#   internal                  the name of a built-in panel connector (eDP, LVDS)
# and the backlight device nodes (backlight(8)).
# A connected built-in panel (an eDP or LVDS connector) is lit when a backlight node reports a
# brightness above zero. Connected external connectors have no backlight (a discrete card's HDMI or
# DisplayPort, or an external display on a laptop whose eDP is off or closed): each is judged by
# whether a mode was set, lit when it is driven and dark when it is not. "No display" needs the
# sysctl tree to list connectors and every one of them to be external and disconnected. No
# connector listed at all, or a built-in connector that is not connected (a panel the driver did
# not detect looks the same as a closed lid), keeps the old rule: dark, so the boot guard stops the
# next boot from loading into a dark screen. The kernel messages name no connector for a mode set,
# so with several connected external connectors the one modeset is shared and reported as such.
# State, printed on the first line:
#   lit        attach and display core ok, a connector connected, and the panel on
#   nodisplay  external connectors only and none connected: the driver is fine, there is nothing to light
#   dark       something is missing or failed; the lines after it say what
#   unknown    the evidence could not be read (dmesg or sysctl empty or failing, backlight
#              unreadable); never reported as dark. The lines after it say what could not be read
# Unknown is reported when a source cannot be read and no other evidence already shows the panel
# dark (a failure the driver reported, or a missing connector that was read). A connector, a modeset
# or a backlight that appears late is waited for, up to panel_connector_wait seconds
# (tunables.table). The matched lines and one "connector NAME STATUS [driven|not-driven]" line per
# connector are kept in the state directory (panel.evidence).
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
# only nodes named for amdgpu count. With no unit in the line, or a sysctl tree that does not
# name it, every connector counts and the evidence file says so.
pm_unit() { printf '%s\n' "$1" | sed -n 's/.* for \(drm[a-z]*[0-9][0-9]*\) .*/\1/p' | sed -n 1p; }
PM_W=20 PM_CW=30
pm_wait() { # PM_W: seconds to wait for the driver to attach; PM_CW: for a connector, a modeset and the backlight
	rt_table_ok || die 1 "the tunables table is broken: $TUNE_WHY" "reinstall the package"
	rt_get panel_wait; PM_W=$RT_V
	rt_get panel_connector_wait; PM_CW=$RT_V
}
pm_backlight_dir() { if test_harness && [ -n "${STRIX_BACKLIGHT_DIR:-}" ]; then printf '%s\n' "$STRIX_BACKLIGHT_DIR"; else printf '%s\n' /dev/backlight; fi; }
# pm_backlight: prints "ok NODE BRIGHTNESS", "none" (no node), "zero NODE" (a node reads 0) or
# "unreadable NODE" (a node exists and its brightness cannot be read)
pm_backlight() {
	_bd=$(pm_backlight_dir); _any=; _bad=
	_zero=
	for _n in "$_bd"/amdgpu*; do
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
# pm_connectors SYSCTL-FILE: "NAME STATUS" for every connector the sysctl tree lists; the one
# connector-line marker is the grammar, with the name as its first group and the status as its second
pm_connectors() {
	_cre=$(pm_re connector-line)
	[ -n "$_cre" ] || return 0
	sed -n -E "s/.*${_cre}/\\1 \\2/p" "$1" 2>/dev/null
}
# pm_internal LINES: the names in "NAME STATUS" LINES that are built-in panel connectors
pm_internal() {
	_ire=$(pm_re internal)
	[ -n "$_ire" ] || return 0
	printf '%s\n' "$1" | awk 'NF { print $1 }' | grep -E -- "$_ire"
	return 0
}
# pm_report CONNECTORS DRIVEN: one "connector NAME STATUS" line per connector; for a connected one
# also driven, driven-shared (one modeset for several connectors) or not-driven when DRIVEN is
# given as yes, shared or no (an external-only machine)
pm_report() {
	printf '%s\n' "$1" | awk -v d="${2:-}" 'NF { if (d != "" && $2 == "connected") print "connector " $1 " " $2 " " (d == "no" ? "not-driven" : d == "shared" ? "driven-shared" : "driven"); else print "connector " $1 " " $2 }'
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
	# phase 2: a connector, the modeset and the backlight can come up after the display core; wait for them
	_i=0; _cl=; _cn=; _bl=none; _sunk=; _mode=nodisplay; _ms=$(pm_scan modeset "$_t/dmesg")
	_unit=$(pm_unit "$_ao"); _bound=unit-unknown
	while :; do
		if sysctl -a > "$_t/sysctl" 2>/dev/null && [ -s "$_t/sysctl" ]; then
			_sunk=; _src=$_t/sysctl; _bound=unit-unknown
			if [ -n "$_unit" ] && grep -qF -- ".$_unit." "$_t/sysctl"; then grep -F -- ".$_unit." "$_t/sysctl" > "$_t/sysctl.unit"; _src=$_t/sysctl.unit; _bound=$_unit; fi
			_cl=$(pm_connectors "$_src")
		else _sunk=1; _cl=; fi
		_cn=$(printf '%s\n' "$_cl" | awk '$2 == "connected"')
		_bl=$(pm_backlight)
		# internal: a built-in connector is connected, or nothing is connected and either no connector is
		# listed or a built-in one is (the old rule: dark); external: only other connectors are connected;
		# nodisplay: connectors are listed, all external and all disconnected
		if [ -n "$(pm_internal "$_cn")" ]; then _mode=internal
		elif [ -n "$_cn" ]; then _mode=external
		elif [ -n "$_sunk" ] && [ "$_bl" = none ]; then _mode=nodisplay   # an unreadable tree and no backlight: reported unknown below
		elif [ -z "$_cl" ] || [ -n "$(pm_internal "$_cl")" ]; then _mode=internal
		else _mode=nodisplay; fi
		if pm_dmesg "$_t/dmesg.n" && [ -s "$_t/dmesg.n" ]; then
			mv -f "$_t/dmesg.n" "$_t/dmesg"
			_ao=$(pm_scan attach-ok "$_t/dmesg"); _af=$(pm_scan attach-fail "$_t/dmesg")
			_do=$(pm_scan dc-ok "$_t/dmesg"); _df=$(pm_scan dc-fail "$_t/dmesg")
			_ms=$(pm_scan modeset "$_t/dmesg")
		fi
		if [ -n "$_af" ] || [ -n "$_df" ] || [ -z "$_ao" ] || [ -z "$_do" ]; then _cw=0; break; fi   # already failed: nothing to wait for
		if [ -z "$_sunk" ] && [ -n "$_cn" ]; then
			case $_mode in
			internal) case $_bl in ok*|unreadable*) break ;; esac ;;
			external) [ -z "$_ms" ] || break ;;
			esac
		fi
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
	_drv=
	if [ "$_mode" = external ]; then
		if [ -z "$_ms" ]; then _drv=no
		elif [ "$(printf '%s\n' "$_cn" | grep -c .)" -gt 1 ]; then _drv=shared
		else _drv=yes; fi
	fi
	_rep=$(pm_report "$_cl" "$_drv")
	{ printf '%s\n' "$_ao" "$_af" "$_do" "$_df" "$_co" "$_ms" "$_rep"; printf 'bound-to %s\n' "$_bound"; printf 'ip-check dcn observed %s expected %s\n' "${_dcnobs:-none}" "${_dcnexp:-none}"; printf 'backlight %s\n' "$_bl"; } | grep -v '^$' > "$STATE/panel.evidence" 2>/dev/null
	rm -rf "${_t:?}"
	_st=lit
	_why=
	_pos=   # positive evidence of a dark panel: something the driver or the connectors said, not something missing
	if [ -n "$_af" ]; then _st=dark; _pos=1; _why="$_why the driver reported a failure: $(printf '%s' "$_af" | sed -n 1p);"; fi
	if [ -z "$_ao" ]; then _st=dark; _why="$_why amdgpu never reported that it registered (waited ${_w}s);"; fi
	if [ -n "$_df" ]; then _st=dark; _pos=1; _why="$_why the display core failed: $(printf '%s' "$_df" | sed -n 1p);"; fi
	if [ -z "$_do" ]; then _st=dark; _why="$_why the display core did not report initialising;"; fi
	if [ -n "$_sunk" ]; then
		[ "$_st" = dark ] || _st=unknown
		_why="$_why the sysctl tree could not be read or is empty, so no connector could be checked;"
	elif [ "$_mode" = internal ]; then
		[ -n "$_cn" ] || { _st=dark; _why="$_why no connector reports connected (waited ${_cw}s for one);"; }
	elif [ "$_mode" = external ]; then
		if [ "$_drv" = no ]; then
			_st=dark   # no modeset line is a missing line, not proof: the driver prints it once, and the buffer may have lost it
			_why="$_why$(printf '%s\n' "$_cn" | awk -v w="$_cw" '{ printf " %s is connected but nothing is driven on it (no picture was sent to it; no mode was set in %ss);", $1, w }')"
		fi
	elif [ "$_st" = lit ]; then
		_st=nodisplay
		_cs=$(printf '%s' "$_rep" | sed 's/^connector //' | paste -sd, - | sed 's/,/, /g')
		_why="$_why no display is connected (waited ${_cw}s for one); connectors: ${_cs:-none listed};"
	fi
	if [ "$_mode" = internal ]; then
		case $_bl in
		none) [ "$_st" = dark ] || _st=unknown; _why="$_why no amdgpu backlight evidence (waited ${_cw}s);" ;;
		zero*) _st=dark; _pos=1; _why="$_why the backlight ${_bl#zero } reads brightness 0;" ;;
		unreadable*) [ "$_st" = dark ] || _st=unknown; _why="$_why the backlight ${_bl#unreadable } cannot be read;" ;;
		esac
	fi
	if [ -n "$_ipmis" ]; then
		[ "$_st" = dark ] || _st=unknown
		_why="$_why the display core reports DCN $_dcnobs but this package's table expects DCN $_dcnexp for this device ID, so it may be a different chip than the table says;"
	fi
	# a driver that was loaded earlier has printed its "initialised" lines once, and the buffer may have lost them: with
	# nothing positive against the panel, the answer is that nothing can be told, never dark
	if [ "${PM_RELOAD:-}" = 1 ] && [ "$_st" = dark ] && [ -z "$_pos" ]; then _st=unknown; _why="$_why cannot tell from the evidence left;"; fi
	printf '%s\n' "$_st"
	if [ "$_st" = lit ]; then
		printf '%s\n' "$_cn" | awk -v d="$_drv" 'NF { print "connector: " $1 " " $2 (d == "yes" ? " driven" : d == "shared" ? " driven (one mode set for several connectors; the kernel messages name none)" : "") }'
		[ "$_mode" != internal ] || printf 'backlight: %s brightness %s\n' "$(printf '%s' "$_bl" | cut -d' ' -f2)" "$(printf '%s' "$_bl" | cut -d' ' -f3)"
		[ -z "$_co" ] || printf 'console: %s\n' "$(printf '%s' "$_co" | sed -n 1p)"
	else
		printf '%s\n' "${_why# }"
	fi
	return 0
}
