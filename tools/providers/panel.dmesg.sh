# shellcheck shell=sh
# panel provider (real): reads what the kernel says after amdgpu loaded and decides whether
# the panel is lit. Evidence comes from the kernel message buffer and the sysctl tree, using
# the patterns in panel.markers (kind and extended regex per line):
#   attach-ok / attach-fail   the driver registered, or said it could not
#   dc-ok / dc-fail           the display core initialised, or said it could not
#   console                   the console moved onto the amdgpu frame buffer
#   connector                 a connector reports "connected" in the sysctl tree
# State, printed on the first line: "lit" when attach and display core are ok and a connector
# or the console shows a panel; "dark" otherwise. The lines after it say what was seen and
# what was missing. The matched lines are kept in the state directory for the next look.
# SPDX-License-Identifier: BSD-2-Clause

PANEL_MARKERS=$SHARE/panel.markers
pm_re() { awk -v k="$1" '$1==k { $1=""; sub(/^ +/,""); print }' "$PANEL_MARKERS" | paste -sd'|' -; }
pm_scan() { # pm_scan KIND SOURCE-FILE: the matching lines
	_re=$(pm_re "$1")
	[ -n "$_re" ] || return 1
	grep -E -- "$_re" "$2" 2>/dev/null
}
PM_W=20
pm_wait() { # PM_W: seconds to wait for the driver to finish attaching
	PM_W=${STRIX_PANEL_WAIT:-20}
	printf '%s\n' "$PM_W" | grep -Eq '^[0-9]{1,3}$' || die 2 "STRIX_PANEL_WAIT must be 0 to 999 seconds" "unset STRIX_PANEL_WAIT"
}

panel_state() {
	[ -r "$PANEL_MARKERS" ] || die 1 "the panel marker table is missing at $PANEL_MARKERS" "reinstall the package"
	pm_wait; _w=$PM_W; _i=0
	_t=$(mktemp -d "${TMPDIR:-/var/tmp}/strix-panel.XXXXXX") || die 1 "cannot create a work directory" "set TMPDIR to a writable directory"
	while :; do
		dmesg > "$_t/dmesg" 2>/dev/null
		sysctl -a > "$_t/sysctl" 2>/dev/null
		_ao=$(pm_scan attach-ok "$_t/dmesg"); _af=$(pm_scan attach-fail "$_t/dmesg")
		_do=$(pm_scan dc-ok "$_t/dmesg"); _df=$(pm_scan dc-fail "$_t/dmesg")
		if [ -n "$_af" ] || [ -n "$_df" ]; then break; fi
		if [ -n "$_ao" ] && [ -n "$_do" ]; then break; fi
		[ "$_i" -ge "$_w" ] && break
		_i=$((_i + 1)); sleep 1
	done
	_co=$(pm_scan console "$_t/dmesg"); _cn=$(pm_scan connector "$_t/sysctl")
	{ printf '%s\n' "$_ao" "$_af" "$_do" "$_df" "$_co" "$_cn"; } | grep -v '^$' > "$STATE/panel.evidence" 2>/dev/null
	rm -rf "${_t:?}"
	_st=lit
	_why=
	if [ -n "$_af" ]; then _st=dark; _why="$_why the driver reported a failure: $(printf '%s' "$_af" | sed -n 1p);"; fi
	if [ -z "$_ao" ]; then _st=dark; _why="$_why amdgpu never reported that it registered (waited ${_w}s);"; fi
	if [ -n "$_df" ]; then _st=dark; _why="$_why the display core failed: $(printf '%s' "$_df" | sed -n 1p);"; fi
	if [ -z "$_do" ]; then _st=dark; _why="$_why the display core did not report initialising;"; fi
	if [ -z "$_cn" ] && [ -z "$_co" ]; then _st=dark; _why="$_why no connector reports connected and the console did not move to the amdgpu frame buffer;"; fi
	printf '%s\n' "$_st"
	if [ "$_st" = lit ]; then
		[ -z "$_cn" ] || printf 'connector: %s\n' "$(printf '%s' "$_cn" | sed -n 1p)"
		[ -z "$_co" ] || printf 'console: %s\n' "$(printf '%s' "$_co" | sed -n 1p)"
	else
		printf '%s\n' "${_why# }"
	fi
	return 0
}
