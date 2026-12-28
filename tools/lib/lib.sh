# shellcheck shell=sh
# strix-amdgpu shared functions (sourced by sbin/strix-amdgpu).
# SPDX-License-Identifier: BSD-2-Clause

PATH=$PATH:/sbin:/usr/sbin:/usr/local/sbin:/usr/local/bin
export PATH

# Exit codes: 1 error, 2 usage, 3 refused (hardware, kernel, not root),
# 4 integrity (size or hash), 5 network, 6 another run holds the lock.
AMD_VENDOR_ID=1002 AMD_VENDOR_HEX=0x1002   # the PCI vendor of the cards the hook serves; devd/strix-amdgpu.conf names the same value
EXIT_ERROR=1 EXIT_USAGE=2 EXIT_REFUSED=3 EXIT_INTEGRITY=4 EXIT_NETWORK=5 EXIT_LOCK=6
. "$LIBEXEC/archive.sh"   # archive_listing_ok, capped_fetch
safe_re='^[A-Za-z0-9._/+-]*$'

say() { printf '%s\n' "$PROG: $*"; }
note() { [ -n "${QUIET:-}" ] || printf '%s\n' "$*"; }

# die CODE MESSAGE [NEXT-STEP]: one message, one next step, exit.
die() {
	_c=$1; _m=$2; _n=${3:-}
	ERR_MSG=$_m; ERR_NEXT=$_n
	printf '%s\n' "$PROG: $_m" >&2
	[ -n "$_n" ] && printf '%s\n' "next: $_n" >&2
	exit "$_c"
}

check_safe() { # check_safe NAME VALUE
	printf '%s\n' "$2" | grep -Eq "$safe_re" || die 2 "$1 contains characters outside A-Za-z0-9._/+-" "use a plain path"
}

# ---- paths -----------------------------------------------------------
R=${STRIX_ROOT:-}
while [ "${R%/}" != "$R" ]; do R=${R%/}; done   # "//" and "/" both mean the real system, never a scratch root
PREFIX=/usr/local   # fixed: the rc script and devd rule name this path
check_safe STRIX_ROOT "$R"
DEST=$R$PREFIX
STATE=$R/var/db/strix-amdgpu
FWDIR=${STRIX_FWDIR:-$R/boot/firmware/amdgpu}
check_safe STRIX_FWDIR "$FWDIR"
case $FWDIR in */amdgpu) ;; *) die $EXIT_USAGE "STRIX_FWDIR must name a directory called amdgpu (gpufw places a set in the manifest's install_dir under its root)" "unset STRIX_FWDIR" ;; esac
if [ -n "$R" ]; then case $FWDIR in */../*|*/..) die $EXIT_USAGE "STRIX_FWDIR must not contain .. (it must stay inside STRIX_ROOT)" "use a plain path" ;; esac; case $FWDIR in "$R"/*) ;; *) die $EXIT_USAGE "STRIX_FWDIR must be inside STRIX_ROOT" "unset STRIX_FWDIR" ;; esac; fi
RCCONF=$R/etc/rc.conf.d/strix_amdgpu
BOOT_DONE=$R/var/run/strix_amdgpu.boot-done   # written when the boot attach has ended, win or lose; /var/run is empty at every boot
LOADERCONF=$R/boot/loader.conf.d/strix-amdgpu.conf
URL=${STRIX_URL:-@URL@}
MANIFEST=$SHARE/devices.manifest
KINDEX=$SHARE/kmods.index
VERSION=$(cat "$SHARE/VERSION" 2>/dev/null) || VERSION=unknown

# ---- versions as string plus integers --------------------------------
ver_part() { # ver_part N
	printf '%s' "$VERSION" | awk -F. -v n="$1" '{ v = $n + 0; printf "%d", v }'
}
VER_MAJOR=$(ver_part 1); VER_MINOR=$(ver_part 2); VER_PATCH=$(ver_part 3)

# ---- pins, version parts ----------------------------------------------
PINS=$SHARE/build.pins
pin() { # pin KEY: the value of a "drmkmod KEY VALUE" line in build.pins
	awk -v k="$1" '$1=="drmkmod" && $2==k { $1=$2=""; sub(/^ +/,""); print; exit }' "$PINS" 2>/dev/null
}
# jverstr STRING: {"string":"6.12.110","major":6,"minor":12,"patch":110} (missing parts are 0)
jverstr() {
	printf '{"string":%s' "$(jstr "$1")"
	_i=1
	for _n in major minor patch; do
		_v=$(printf '%s' "$1" | awk -F. -v n=$_i '{ x = $n; sub(/[^0-9].*$/, "", x); printf "%d", x + 0 }')
		printf ',"%s":%s' "$_n" "$_v"; _i=$((_i + 1))
	done
	printf '}'
}

# ---- loader tunables: one accepted-values table, strictly validated ------
TUNABLES=$SHARE/tunables.table
tune_names() { awk '$1=="knob"{print $2}' "$TUNABLES"; }
tune_kind() { awk -v n="$1" '$1=="knob" && $2==n {print $3; exit}' "$TUNABLES"; }
tune_accepted() { awk -v n="$1" '$1=="knob" && $2==n { $1=$2=$3=""; sub(/^ +/,""); print; exit }' "$TUNABLES"; }
# tune_check NAME VALUE: 0 when the table accepts it; else TUNE_WHY says why
TUNE_WHY=
tune_check() {
	TUNE_WHY=
	_k=$(tune_kind "$1")
	[ -n "$_k" ] || { TUNE_WHY="$1 is not a knob this package sets (known: $(tune_names | tr '\n' ' '))"; return 1; }
	_acc=$(tune_accepted "$1")
	case $_k in
	mask)
		printf '%s\n' "$2" | grep -Eq '^(0x[0-9a-fA-F]{1,8}|0|[1-9][0-9]{0,9})$' || { TUNE_WHY="$1 value '$2' is not a hex (0x...) or decimal number without leading zeros (030 would read as octal)"; return 1; }
		_all=0; for _b in $_acc; do _all=$((_all | _b)); done
		[ $(( $2 & ~_all )) -eq 0 ] || { TUNE_WHY="$1 value '$2' sets bits outside the accepted ones ($_acc)"; return 1; } ;;
	set)
		for _a in $_acc; do [ "$2" = "$_a" ] && return 0; done
		TUNE_WHY="$1 value '$2' is not one of: $_acc"; return 1 ;;
	range)
		printf '%s\n' "$2" | grep -Eq '^-?[0-9]{1,10}$' || { TUNE_WHY="$1 value '$2' is not an integer"; return 1; }
		set -- "$1" "$2" $_acc
		{ [ "$2" -ge "$3" ] && [ "$2" -le "$4" ]; } || { TUNE_WHY="$1 value '$2' is outside $3..$4"; return 1; } ;;
	*) TUNE_WHY="the table has an unknown kind '$_k' for $1"; return 1 ;;
	esac
}
# tune_first CHIP: "NAME VALUE" lines, the first-light values
tune_first() { awk -v c="$1" '$1=="first" && $2==c {print $3, $4}' "$TUNABLES"; }
# tune_table_ok: 3 for a missing chip profile, 1 for an invalid table, 0 for a complete table
tune_table_ok() {
	[ -r "$TUNABLES" ] || { TUNE_WHY="tunables table missing at $TUNABLES"; return 1; }
	rt_table_ok || return 1
	for _c in $(tbl_chips); do
		_first_rows=$(tune_first "$_c")
		[ -n "$_first_rows" ] || { TUNE_WHY="chip $_c has no row for first-light values"; return 3; }
		while read -r _n _v; do
			tune_check "$_n" "$_v" || { TUNE_WHY="first-light value for $_c fails the table: $TUNE_WHY"; return 1; }
		done <<ROWS
$_first_rows
ROWS
	done
}
# Runtime settings: "runtime NAME range LO HI default D" rows in the same table, each with a
# "describe NAME TEXT" line. The environment variable STRIX_<NAME in capitals> overrides the
# default and is checked against the row: an integer from LO to HI (a variable that is set but
# empty is refused too), otherwise refused, never clamped. The names are the ones the tool
# consumes; the table must hold exactly these, each once.
RT_REQUIRED="panel_wait panel_connector_wait"
rt_names() { awk '$1=="runtime"{print $2}' "$TUNABLES"; }
rt_row() { awk -v n="$1" '$1=="runtime" && $2==n && $3=="range" && $5 ~ /^-?[0-9]+$/ && $4 ~ /^-?[0-9]+$/ && $6=="default" && $7 ~ /^-?[0-9]+$/ {print $4 + 0, $5 + 0, $7 + 0; exit}' "$TUNABLES"; }
rt_desc() { awk -v n="$1" '$1=="describe" && $2==n { $1=$2=""; sub(/^ +/,""); print; exit }' "$TUNABLES"; }
rt_env() { printf 'STRIX_%s' "$(printf '%s' "$1" | tr 'a-z' 'A-Z')"; }
# rt_table_ok: only the runtime rows; the panel check depends on these and on no loader row
rt_table_ok() {
	[ -r "$TUNABLES" ] || { TUNE_WHY="tunables table missing at $TUNABLES"; return 1; }
	awk -v req="$RT_REQUIRED" 'BEGIN { nr = split(req, R, " "); for (i = 1; i <= nr; i++) need[R[i]] = 1 }
		$1=="runtime" { if (NF != 7 || $3 != "range" || $6 != "default" || $4 !~ /^-?[0-9]+$/ || $5 !~ /^-?[0-9]+$/ || $7 !~ /^-?[0-9]+$/ || $7 + 0 < $4 + 0 || $7 + 0 > $5 + 0 || seen[$2]++ || !($2 in need)) bad = 1 }
		END { for (k in need) if (!(k in seen)) bad = 1; exit bad }' "$TUNABLES" || { TUNE_WHY="the runtime rows are malformed, repeated, unknown, missing (need: $RT_REQUIRED) or have a default outside their range"; return 1; }
}
RT_V=
rt_get() { # rt_get NAME: sets RT_V to the value in force (environment, else the table default); call it directly, not in $( )
	_row=$(rt_row "$1")
	[ -n "$_row" ] || die 1 "the tunables table has no valid runtime row for $1" "reinstall the package"
	set -- "$1" $_row
	_ev=$(rt_env "$1")
	if eval "[ \"\${$_ev+set}\" = set ]"; then
		eval "_v=\${$_ev}"
		printf '%s\n' "$_v" | grep -Eq '^-?[0-9]{1,6}$' || die 2 "$_ev must be an integer from $2 to $3 (got '$_v')" "unset $_ev"
		_v=$(printf '%s\n' "$_v" | sed -e 's/^\(-\{0,1\}\)0*\([0-9]\)/\1\2/' -e 's/^-0$/0/')   # canonical decimal: no leading zeros (also not octal)
		[ "$_v" -ge "$2" ] && [ "$_v" -le "$3" ] || die 2 "$_ev must be an integer from $2 to $3 (got '$_v')" "unset $_ev"
		RT_V=$_v
	else
		RT_V=$4
	fi
}
# tune_effective CHIP "NAME=VALUE ...": first-light values with the overrides applied, "NAME VALUE" lines
tune_effective() {
	_ov=$2
	tune_first "$1" | while read -r _n _v; do
		for _o in $_ov; do [ "${_o%%=*}" = "$_n" ] && _v=${_o#*=}; done
		printf '%s %s\n' "$_n" "$_v"
	done
	for _o in $_ov; do
		tune_first "$1" | awk -v n="${_o%%=*}" '$1==n{f=1} END{exit !f}' || printf '%s %s\n' "${_o%%=*}" "${_o#*=}"
	done
}

# sed_escape TEXT: TEXT as the replacement part of a sed s||| command (the delimiter, & and the backslash escaped)
sed_escape() { printf '%s\n' "$1" | sed -e 's/[\\&|]/\\&/g'; }

# ---- JSON ------------------------------------------------------------
jstr() { printf '"%s"' "$(printf '%s' "$1" | tr '\001-\037\177' ' ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"; }
jbool() { [ "$1" = 1 ] && printf true || printf false; }
jver() { printf '{"string":%s,"major":%s,"minor":%s,"patch":%s}' "$(jstr "$VERSION")" "$VER_MAJOR" "$VER_MINOR" "$VER_PATCH"; }

# ---- hashing ---------------------------------------------------------
sha_of() { # sha_of FILE
	if command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"
	else sha256sum "$1" | awk '{print $1}'; fi
}
size_of() { wc -c < "$1" | tr -d ' '; }

# ---- providers -------------------------------------------------------
# Each kind (pci kernel id fetch kmod kld panel net) has implementations in
# providers/<kind>.<name>.sh. The installed tool always uses the real ones. A test
# provider (a fixture or mock, kept under tests/) can be chosen only by the test
# harness: STRIX_TEST_HARNESS=1, and either a scratch STRIX_ROOT or a real (not root) user
# who cannot change the system anyway. Outside the harness, STRIX_PROVIDER_<KIND> and
# STRIX_PROVIDER_PATH are refused, so root on the real system never runs a test provider.
test_harness() { [ "${STRIX_TEST_HARNESS:-}" = 1 ] && { [ -n "$R" ] || [ "$(id -u)" != 0 ]; }; }
load_provider() { # load_provider KIND DEFAULT
	_k=$1; _K=$(printf '%s' "$_k" | tr a-z A-Z)
	eval "_e=\${STRIX_PROVIDER_$_K:-}"
	if { [ -n "$_e" ] || [ -n "${STRIX_PROVIDER_PATH:-}" ]; } && ! test_harness; then
		_what=
		for _x in PATH PCI KERNEL ID FETCH KMOD KLD PANEL NET; do
			eval "_v=\${STRIX_PROVIDER_$_x:-}"
			[ -z "$_v" ] || _what="$_what${_what:+ }STRIX_PROVIDER_$_x"
		done
		die 2 "$_what select(s) a test provider; test providers are refused outside the test harness" "unset $_what; the installed tool uses the real providers"
	fi
	_n=${_e:-$2}
	printf '%s\n' "$_n" | grep -Eq '^[a-z0-9]+$' || die 2 "provider name '$_n' for $_k is not [a-z0-9]+" "unset STRIX_PROVIDER_$_K"
	_f=
	_dirs=
	test_harness && _dirs=${STRIX_PROVIDER_PATH:-}
	_ifs=$IFS; IFS=:   # a colon list; directory names may hold spaces
	for _d in $_dirs "$LIBEXEC/providers"; do
		[ -n "$_d" ] && [ -f "$_d/$_k.$_n.sh" ] && { _f=$_d/$_k.$_n.sh; break; }
	done
	IFS=$_ifs
	[ -n "$_f" ] || die 2 "no $_k provider named '$_n'" "unset STRIX_PROVIDER_$_K"
	. "$_f"
}

# ---- manifest --------------------------------------------------------
# devices.manifest lines: "revision R", "id VVVV:DDDD",
# "file NAME SIZE SHA256", "optional NAME SIZE SHA256".
man_revision() { sed -n 's/^revision //p' "$MANIFEST" | sed -n 1p; }
# firmware lines of the selected chip's set (FWSET): "kind name size sha"
man_files() { awk -v s="$FWSET" '($1=="file"||$1=="optional") && $2==s {print $1, $3, $4, $5}' "$MANIFEST"; }
man_all_files() { awk '$1=="file"||$1=="optional"{print $1, $3, $4, $5}' "$MANIFEST"; }
# the device table: "family NAME flags ..." and "chip NAME" blocks of "key value" lines
tbl_chips() { awk '$1=="chip"{print $2}' "$MANIFEST"; }
chip_field() { # chip_field CHIP KEY: the rest of the line (several lines are joined by spaces)
	awk -v c="$1" -v k="$2" '$1=="chip"{cur=$2; next} cur==c && $1==k { $1=""; sub(/^ /,""); printf "%s%s", (n++ ? " " : ""), $0 } END{print ""}' "$MANIFEST"
}
family_flags() { awk -v f="$1" '$1=="family" && $2==f { $1=$2=""; sub(/^ +/,""); print }' "$MANIFEST"; }
chip_flags() { echo "$(family_flags "$(chip_field "$1" family)") $(chip_field "$1" flags)" | tr -s ' '; }
# select a chip: sets CHIP, CHIP_NAME, CHIP_TARGET, FWSET
CHIP= CHIP_NAME= CHIP_TARGET= FWSET=
chip_select() {
	CHIP=$1; CHIP_NAME=$(chip_field "$1" name); CHIP_TARGET=$(chip_field "$1" target); FWSET=$(chip_field "$1" fwset)
}
# board decorators: "board SUBVENDOR:SUBDEVICE LABEL" lines inside a chip. A board only adds a
# label; no chip needs one, and an unknown board is the plain family base ("generic").
fam_json() { # the family-table row for an ID as JSON (known false when the ID is not in the table)
	_fl=$(fam_line "$1")
	if [ -z "$_fl" ]; then printf '{"known":false}'; return; fi
	printf '{"known":true,"chip":%s,"status":%s,"gc":%s,"basis":%s,"name":%s}' "$(jstr "$(fam_get chip "$_fl")")" "$(jstr "$(fam_get status "$_fl")")" "$(jstr "$(fam_get gc "$_fl")")" "$(jstr "$(fam_get basis "$_fl")")" "$(jstr "$(fam_get name "$_fl")")"
}
board_label() { # board_label CHIP SUBVENDOR:SUBDEVICE
	_bl=$(awk -v c="$1" -v s="$2" '$1=="chip"{cur=$2; next} cur==c && $1=="board" && $2==s { $1=$2=""; sub(/^ +/,""); print; exit }' "$MANIFEST")
	printf '%s\n' "${_bl:-generic}"
}
chip_ip_json() { # {"gc":"11.5.0",...} from the chip's ip line
	printf '{'; _first=1
	for _kv in $(chip_field "$1" ip); do
		printf '%s"%s":"%s"' "$([ $_first = 1 ] || printf ,)" "${_kv%%=*}" "${_kv#*=}"; _first=0
	done
	printf '}'
}
name_ok() { printf '%s\n' "$1" | grep -Eq '^[a-z0-9_]+\.bin$'; }
man_check() { # the manifest is part of the package; refuse a malformed one
	[ -r "$MANIFEST" ] || die 1 "manifest missing at $MANIFEST" "reinstall the package"
	man_all_files | while read _kind _n _s _h; do
		name_ok "$_n" && printf '%s\n' "$_s" | grep -Eq '^[0-9]+$' && printf '%s\n' "$_h" | grep -Eq '^[0-9a-f]{64}$' || exit 1
	done || die 1 "manifest has a malformed file line" "reinstall the package"
	for _c in $(tbl_chips); do
		printf '%s\n' "$_c" | grep -Eq '^[a-z0-9]+$' && [ -n "$(chip_field "$_c" fwset)" ] && [ -n "$(chip_field "$_c" name)" ] || die 1 "manifest has a malformed chip entry" "reinstall the package"
		case $(chip_field "$_c" target) in product|test) ;; *) die 1 "manifest chip $_c has no valid target" "reinstall the package" ;; esac
	done
}

# ---- hardware gate ---------------------------------------------------
# Keys on the AMD display class plus the device ID, looked up in the manifest (supported and test chips)
# and in the family table (share/strix-amdgpu/families.table, generated from pci.ids, the Mesa AMD tables
# and the linux-firmware names). The ID is the first-pass match; the family key is the GC/DCN version
# the device reports once the driver is up (the panel check cross-checks it). Resolved live each time.
HW_VENDOR= HW_DEVICE= HW_STRIX=0 HW_CHIP=
TESTDEV=
# Resolve the GPU live from the PCI list against the device table: an ID the manifest lists
# (product chips first). Sets HW_*, and selects the chip.
FAMILIES=$SHARE/families.table
fam_line() { [ -r "$FAMILIES" ] && awk -v i="$1" '$1=="id" && $2==i { print; exit }' "$FAMILIES"; }
fam_get() { # fam_get KEY LINE: the word after KEY (name is the rest of the line)
	if [ "$1" = name ]; then printf '%s\n' "$2" | sed 's/.* name //'; else printf '%s\n' "$2" | awk -v k="$1" '{ for (i = 2; i < NF; i++) if ($i == k) { print $(i + 1); exit } }'; fi
}
fam_source() { awk -v n="$1" '$1=="source" && $2==n { print $3 }' "$FAMILIES" | sed -n 1p; }
hw_resolve() {
	HW_VENDOR= HW_DEVICE= HW_SUBSYS= HW_STRIX=0 HW_CHIP=
	_pcilist=$(pci_list) || exit $?
	_amd=$(printf '%s\n' "$_pcilist" | awk '$1=="1002" && substr($3,1,2)=="03" {print $1, $2, ($4 == "" ? "0000" : $4), ($5 == "" ? "0000" : $5)}')
	[ -n "$_amd" ] || return 1
	for _pass in product test; do
		for _c in $(tbl_chips); do
			[ "$(chip_field "$_c" target)" = $_pass ] || continue
			while read _v _d _sv _sd; do
				for _i in $(chip_field "$_c" id); do
					[ "$_i" = "$_v:$_d" ] && { HW_VENDOR=$_v HW_DEVICE=$_d HW_SUBSYS=$_sv:$_sd HW_CHIP=$_c; chip_select "$_c"; HW_STRIX=1; return 0; }
				done
			done <<EOT
$_amd
EOT
		done
	done
	read HW_VENDOR HW_DEVICE _sv _sd <<EOT
$_amd
EOT
	HW_SUBSYS=$_sv:$_sd
	return 1
}
# The gate: a supported chip is required; a test chip also needs --test-device.
gate_hardware() {
	if ! hw_resolve; then
		if [ -n "$HW_VENDOR" ]; then
			_fl=$(fam_line "$HW_VENDOR:$HW_DEVICE")
			if [ -n "$_fl" ]; then
				die 3 "AMD display device $HW_VENDOR:$HW_DEVICE is recognized as $(fam_get name "$_fl") (chip $(fam_get chip "$_fl"), GC $(fam_get gc "$_fl")), but this package has no pinned firmware set for it, so nothing was changed" "support is added as data: a chip entry and its firmware set in devices.manifest; strix-amdgpu check --json shows the family"
			fi
			die 3 "AMD display device $HW_VENDOR:$HW_DEVICE is not a known AMD GPU ID (pci.ids $(fam_source pci.ids), Mesa AMD tables $(fam_source mesa-amd-tables | cut -c1-8) as recorded in the package), so nothing was changed" "if it is a real AMD GPU, report the ID; the package supports the Radeon 890M (Strix Point) in any machine that has it"
		fi
		die 3 "no Radeon 890M (Strix Point) found; this package supports the Radeon 890M (Strix Point), whatever machine it is in" "nothing to do on this machine"
	fi
	if [ "$CHIP_TARGET" = test ]; then
		[ -n "$TESTDEV" ] || die 3 "found $CHIP_NAME ($HW_VENDOR:$HW_DEVICE): a test device, not the product target (Radeon 890M, Strix Point)" "to test the package on it, run again with --test-device"
		note "NOTE: $CHIP_NAME is a test target, not the product target (Radeon 890M, Strix Point)."
	fi
}

# ---- root, lock ------------------------------------------------------
need_root() {
	[ -z "$R" ] || return 0
	[ "$(id_uid)" = 0 ] || die 3 "must run as root" "run again as root: su root -c 'strix-amdgpu $CMD'"
}
LOCKED=0
# The lock is the directory $STATE/lock holding a record "pid" (line 1: the pid, line 2: the
# process start time, so a reused pid is not mistaken for the owner).
# ps prints lstart in the caller's TZ and locale; pin both so the record compares equal in any environment.
proc_start() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//'; }
lock_live() { # lock_live PID START: is that process, started at that time, still running
	printf '%s\n' "$1" | grep -Eq '^[0-9]+$' || return 1
	kill -0 "$1" 2>/dev/null || return 1
	[ -z "$2" ] || [ "$(proc_start "$1")" = "$2" ]
}
lock_record() { # write this process as the owner, complete or not at all
	{ echo $$; proc_start $$; } > "$1/pid.$$" && mv -f "$1/pid.$$" "$1/pid"
}
# Take over a lock judged stale. Only one taker at a time (the mutex is a mkdir whose record
# holds the taker's pid and start time), and the lock is removed only if it still holds the
# very record that was judged stale, so a lock a live run took in between is never removed.
lock_takeover() { # lock_takeover PID START
	_me=$(proc_start $$)   # before the mutex exists, so the record is written at once after the mkdir
	mkdir "$STATE/lock.take" 2>/dev/null || return 1
	printf '%s\n%s\n' $$ "$_me" > "$STATE/lock.take/pid" 2>/dev/null
	_done=1
	if [ "$(sed -n 1p "$STATE/lock/pid" 2>/dev/null)" = "$1" ] && [ "$(sed -n 2p "$STATE/lock/pid" 2>/dev/null)" = "$2" ] && ! lock_live "$1" "$2"; then
		rm -rf "${STATE:?}/lock"; _done=0
	fi
	rm -rf "${STATE:?}/lock.take"
	return $_done
}
# A taker that crashed leaves its mutex behind. It is dead when its recorded pid is gone or now
# belongs to another process (start time differs); a record not yet written gets a short grace.
# Removal is one rename, so only one run wins it.
lock_take_gone() { # lock_take_gone: is the takeover mutex's owner gone; if so remove it
	_tp=$(sed -n 1p "$STATE/lock.take/pid" 2>/dev/null); _ts=$(sed -n 2p "$STATE/lock.take/pid" 2>/dev/null)
	if [ -z "$_tp" ]; then
		_tempty=$((_tempty + 1)); [ $_tempty -gt 5 ] || return 1
	elif lock_live "$_tp" "$_ts"; then
		return 1
	fi
	_tempty=0
	mv "$STATE/lock.take" "$STATE/lock.take.gone.$$" 2>/dev/null && rm -rf "${STATE:?}/lock.take.gone.$$"
	return 0
}
# Waits between failed passes grow, and the passes are capped: this runs from rc as root before
# login, so it must end, with a message, rather than spin.
LOCK_PASSES=6
lock_nap() { # lock_nap PASS
	case $1 in 1) sleep 0.1 ;; 2) sleep 0.2 ;; 3) sleep 0.4 ;; 4) sleep 0.8 ;; *) sleep 1 ;; esac
}
lock_take() { # lock_take [WAIT-SECONDS]
	_w=${1:-0}; _nopid=0; _tempty=0; _fail=0; _busy=0; _norec=0
	mkdir -p "$STATE" 2>/dev/null || die 1 "cannot create $STATE" "check permissions and free space"
	while :; do
		if mkdir "$STATE/lock" 2>/dev/null; then
			# if a taker removed the directory before the record was written, we do not hold it
			if lock_record "$STATE/lock"; then LOCKED=1; return 0; fi
			rm -rf "${STATE:?}/lock/pid.$$"; rmdir "$STATE/lock" 2>/dev/null
			_norec=$((_norec + 1))
			[ $_norec -lt $LOCK_PASSES ] || die 1 "cannot write the lock record in $STATE" "free space or fix permissions on $STATE, then run again"
			lock_nap $_norec
			continue
		fi
		_p=$(sed -n 1p "$STATE/lock/pid" 2>/dev/null); _st=$(sed -n 2p "$STATE/lock/pid" 2>/dev/null)
		_stale=0
		if [ -z "$_p" ]; then
			# the owner may be between mkdir and writing its record; give it a moment
			_nopid=$((_nopid + 1))
			if [ $_nopid -gt 3 ]; then _stale=1; else sleep 1; continue; fi
		elif ! lock_live "$_p" "$_st"; then
			_stale=1
		fi
		if [ $_stale = 1 ]; then
			# test hook (the harness on a scratch root only): lets a test act between the judgement and the takeover
			if test_harness && [ -n "${STRIX_MOCK_LOCK_RACE:-}" ]; then sh "$STRIX_MOCK_LOCK_RACE"; fi
			if lock_takeover "$_p" "$_st"; then _nopid=0; _busy=0; _fail=0; continue; fi
			if [ -d "$STATE/lock.take" ]; then
				# another taker is at work, or a crashed one left its mutex behind
				if lock_take_gone; then
					_fail=$((_fail + 1))
					[ $_fail -lt $LOCK_PASSES ] || die 1 "cannot remove the dead takeover record in $STATE" "make $STATE writable, then run again"
					lock_nap $_fail; continue
				fi
				_busy=$((_busy + 1))
				[ $_busy -lt $LOCK_PASSES ] || die 6 "another strix-amdgpu run is taking over the lock in $STATE" "wait for it to finish, then run again"
				lock_nap $_busy
			else
				# no taker holds the mutex and we could not make it: the state directory is not writable
				_fail=$((_fail + 1))
				[ $_fail -lt $LOCK_PASSES ] || die 1 "cannot recover the stale lock in $STATE (it is not writable or is full)" "make $STATE writable, then run again"
				lock_nap $_fail
			fi
			continue
		fi
		[ "$_w" -gt 0 ] 2>/dev/null || die 6 "another strix-amdgpu run (pid ${_p:-unknown}) holds the lock" "wait for it to finish, then run again"
		_w=$((_w - 1)); sleep 1
	done
}
lock_drop() { [ $LOCKED = 1 ] && rm -rf "$STATE/lock"; LOCKED=0; }

# ---- journal: every change is undoable ------------------------------
WORK= TXN=0 NBAK=0
jr() { [ $TXN = 1 ] && printf '%s\n' "$1" >> "$WORK/journal"; }
mkdirs() {
	[ -d "$1" ] && return 0
	mkdirs "$(dirname "$1")"
	mkdir "$1" 2>/dev/null || die 1 "cannot create directory $1" "check permissions and free space"
	jr "rmdir $1"; echo "$1" >> "$WORK/newdirs"
}
place() { # place SRC DEST MODE
	_d=$(dirname "$2")
	mkdirs "$_d"
	[ -L "$_d" ] && die 1 "$_d is a symbolic link; refusing to write through it" "replace it with a real directory"
	[ -L "$2" ] && die 1 "$2 is a symbolic link; refusing to write through it" "remove it, then run again"
	if [ -e "$2" ]; then
		NBAK=$((NBAK + 1)); mkdir -p "$WORK/bak"
		cp -p "$2" "$WORK/bak/$NBAK" || die 1 "cannot back up $2" "check free space"
		jr "restore $2 $WORK/bak/$NBAK"
	else
		jr "rm $2"
	fi
	_t=$(mktemp "$_d/.strix.XXXXXX") || die 1 "cannot write in $_d" "check permissions and free space"
	if cp "$1" "$_t" && chmod "$3" "$_t" && mv -f "$_t" "$2"; then :; else
		rm -f "$_t"; die 1 "cannot write $2" "check permissions and free space"
	fi
	echo "$2" >> "$WORK/newfiles"
}
rollback() {
	[ -s "$WORK/journal" ] || return 0
	awk '{a[NR]=$0} END{for(i=NR;i>0;i--)print a[i]}' "$WORK/journal" | while read _op _a _b; do
		case $_op in
		rm) rm -f "$_a" ;;
		restore) cp -p "$_b" "$_a" ;;
		rmdir) rmdir "$_a" 2>/dev/null ;;
		esac
	done
	say "install failed part way; every change was undone" >&2
}
BOOT_MARK=   # set by attach: the cleanup then leaves the boot-done mark, win or lose
cleanup() {
	_rc=$?
	trap - EXIT INT TERM HUP
	[ $TXN = 1 ] && rollback
	if [ $_rc -ne 0 ] && [ -n "$ERR_MSG" ] && [ -d "$STATE" ] && [ -w "$STATE" ]; then
		printf '%s\n%s\n' "$ERR_MSG" "$ERR_NEXT" > "$STATE/last_error" 2>/dev/null
	fi
	lock_drop
	[ -n "$WORK" ] && [ -d "$WORK" ] && rm -rf "$WORK"
	[ -z "$BOOT_MARK" ] || { mkdir -p "${BOOT_DONE%/*}" 2>/dev/null && : > "$BOOT_DONE"; }
	exit $_rc
}
ERR_MSG= ERR_NEXT=
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
mkwork() {
	WORK=$(mktemp -d "${TMPDIR:-/var/tmp}/strix-amdgpu.XXXXXX") || die 1 "cannot create a work directory in ${TMPDIR:-/var/tmp}" "set TMPDIR to a writable directory"
	# a path with spaces or odd characters breaks sha256(1) and the build; refuse it before any download
	case $WORK in *[!A-Za-z0-9._/+-]*) _w=$WORK; rm -rf "$WORK"; die 2 "the work directory $_w has characters outside A-Za-z0-9._/+-" "set TMPDIR to a plain path" ;; esac
	: > "$WORK/journal"; : > "$WORK/newfiles"; : > "$WORK/newdirs"
}

# ---- operator feedback ----------------------------------------------
# Errors reach the person looking at a dark panel: stderr, syslog (real root
# only) and the console, which is the only place a dark-panel user can read.
feedback() { # feedback MESSAGE NEXT
	# text that came from dmesg, sysctl or a file never reaches the console with control characters
	_msg=$(printf '%s' "$PROG: $1 The panel stays on the firmware framebuffer or dark. Next: $2" | LC_ALL=C tr -d '\000-\010\013-\037\177')
	printf '%s\n' "$_msg" >&2
	_con=${STRIX_CONSOLE:-}
	[ -z "$_con" ] && [ -z "$R" ] && _con=/dev/console
	[ -n "$_con" ] && [ -w "$_con" ] && printf '\n%s\n' "$_msg" >> "$_con" 2>/dev/null
	[ -z "$R" ] && command -v logger >/dev/null 2>&1 && logger -t strix-amdgpu -- "$_msg"
	return 0
}

# ---- provider defaults -------------------------------------------------
# A provider that has nothing to say about local sources (the mocks) gets these;
# a real provider redefines them when it is loaded.
kmod_src_local() { return 1; }
kmod_need_src() { return 0; }
kld_loaded() { return 1; }   # the real kld provider asks the kernel; one that loads nothing has loaded nothing

# The test harness (and only it) may turn off the tool's own pre-load checks so a test can reach
# the load provider's own refusals, which stand on their own.
skip_checks() { test_harness && [ -n "${STRIX_TEST_NOCHECK:-}" ]; }
