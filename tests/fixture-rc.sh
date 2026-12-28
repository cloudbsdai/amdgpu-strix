# shellcheck shell=sh
# Copyright (c) 2026 REVYTECH, Inc.
# SPDX-License-Identifier: BSD-2-Clause
# Source after setting T, SRC and TOOL. Keep real load_rc_config and checkyesno.
sed "s|for _d in /etc |for _d in \$STRIX_ROOT/etc |" /etc/rc.subr > "$T/subr"
cat >> "$T/subr" <<'RC'
_rc_conf_loaded=true
local_startup=$STRIX_ROOT/usr/local/etc/rc.d
[ ! -f "$STRIX_ROOT/etc/rc.conf" ] || . "$STRIX_ROOT/etc/rc.conf"
[ ! -f "$STRIX_ROOT/etc/rc.conf.local" ] || . "$STRIX_ROOT/etc/rc.conf.local"
RC
sed "s|/etc/rc.subr|$T/subr|;s|/usr/local/sbin/strix-amdgpu attach|echo enabled|" "$SRC/rc.d/strix_amdgpu" > "$T/service"
