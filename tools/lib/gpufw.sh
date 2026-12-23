# shellcheck shell=sh
# gpufw.sh: how strix-amdgpu uses gpufw (sourced by sbin/strix-amdgpu after lib.sh). gpufw is the
# only thing that fetches or hashes firmware here: the boot hook and the devd hook call it, and
# the driver is loaded only after it has verified the whole set of the device.
# SPDX-License-Identifier: BSD-2-Clause

GPUFW_DEFAULT_ROOT=/boot/firmware
GPUFW_DEFAULT_MANIFEST=/usr/local/share/gpufw/manifest.json
GPUFW_FETCHER_NAME=gpufw-fetch.sh
GPUFW_MANIFEST=$TREE/share/gpufw/manifest.json
GPUFW_ROOT=$(dirname "$FWDIR")
GPUFW=$BIN/gpufw
GPUFW_FETCHER=
GPUFW_TRUSTED=   # set only by strix-amdgpu itself around a call it has built every option of; never taken from the environment
# exit statuses of gpufw (gpufw(8)) and what this tool exits with for each
GW_EXIT_FILES=1 GW_EXIT_WRONG_USE=2 GW_EXIT_UNAVAILABLE=3 GW_EXIT_LOCKED=4
EXIT_REFUSED=3 EXIT_INTEGRITY=4 EXIT_NETWORK=5 EXIT_LOCK=6 EXIT_ERROR=1
GW_RC=0 GW_REASON= GW_WORD= GW_BAD=

# The test harness (and only it) may name another gpufw, so a test can read the order of calls.
if [ -n "${STRIX_GPUFW:-}" ]; then
	test_harness || die 2 "STRIX_GPUFW selects a test gpufw; it is refused outside the test harness" "unset STRIX_GPUFW"
	GPUFW=$STRIX_GPUFW
fi

# gpufw_source: where gpufw gets a file. The manifest's own addresses are used unless the run
# names another source (STRIX_FW_URL, or a package whose firmware manifest has no source
# template and so is served from the release directory); then the fetcher shim rewrites them.
gpufw_source() {
	STRIX_FW_SRC_TEMPLATE=; GPUFW_FETCHER=
	_tpl=${STRIX_FW_URL:-}
	[ -n "$_tpl" ] || [ -n "$(man_fwsource url)" ] || _tpl="$URL/firmware/@NAME@"
	_tpl=$(printf '%s\n' "$_tpl" | sed "s|@COMMIT@|$(man_fwsource commit)|g")
	STRIX_FW_SRC_TEMPLATE=$_tpl; export STRIX_FW_SRC_TEMPLATE
	if [ -n "$_tpl" ] || [ -n "${STRIX_PROVIDER_FETCH:-}" ]; then GPUFW_FETCHER=$LIBEXEC/$GPUFW_FETCHER_NAME; fi
}

# gpufw_run ARGS...: gpufw with the root, manifest and source this run uses. Options that are
# the installed defaults are not passed, so a delegated root run (doas) is not refused for them.
gpufw_run() {
	[ -z "$FROMDIR" ] || set -- --from "$(cd "$FROMDIR" && pwd)" "$@"
	[ -z "$GPUFW_FETCHER" ] || set -- --fetcher "$GPUFW_FETCHER" "$@"
	[ "$GPUFW_MANIFEST" = "$GPUFW_DEFAULT_MANIFEST" ] || set -- --manifest "$GPUFW_MANIFEST" "$@"
	[ "$GPUFW_ROOT" = "$GPUFW_DEFAULT_ROOT" ] || set -- --root "$GPUFW_ROOT" "$@"
	# gpufw refuses --root, --manifest, --fetcher and --from when it runs as root for another user (DOAS_USER or
	# SUDO_USER set), so a caller cannot steer a root run. The installer's staging call needs a private root
	# and its own fetcher; strix-amdgpu itself chose every option of that one call, so only there are the two
	# variables cleared. The hook and boot calls pass installed defaults only and keep them.
	if [ -n "${GPUFW_TRUSTED:-}" ]; then
		env -u DOAS_USER -u SUDO_USER "$GPUFW" "$@"
	else
		"$GPUFW" "$@"
	fi
}

# gpufw_call ID COMMAND [ARGS]: run gpufw for the device ID with the output kept. Sets GW_RC, GW_REASON
# (its first complaint), GW_WORD (the named reason) and GW_BAD (each file that is not good, with why).
gpufw_call() {
	_gid=$1; shift
	[ -x "$GPUFW" ] || die $EXIT_ERROR "gpufw is not installed at $GPUFW" "reinstall the package"
	[ -n "$WORK" ] || mkwork
	gpufw_source
	gpufw_run --id "$_gid" "$@" > "$WORK/gw.out" 2> "$WORK/gw.err"
	GW_RC=$?
	GW_REASON=$(sed -n 1p "$WORK/gw.err" | sed 's/^gpufw: //' | LC_ALL=C tr -d '\000-\010\013-\037\177')
	GW_BAD=$(sed -n 's/.*"name": "\([^"]*\)", "ok": false, "reason": "\([^"]*\)".*/\1 (\2)/p' "$WORK/gw.out" | tr '\n' ' ' | sed 's/ $//')
	GW_WORD=failed
	case $GW_BAD in
	"") _w=${GW_REASON%%:*}; case $_w in ""|*[!a-z0-9-]*) ;; *) GW_WORD=$_w ;; esac ;;
	*) GW_WORD=$(printf '%s\n' "$GW_BAD" | sed 's/^[^(]*(\([^)]*\)).*/\1/') ;;
	esac
	return $GW_RC
}

# the one refusal: the reason gpufw gave, once, to the console and syslog, and the exit status of its kind
fw_refuse() {
	case $GW_RC in
	$GW_EXIT_WRONG_USE) _c=$EXIT_REFUSED ;;
	$GW_EXIT_FILES) _c=$EXIT_INTEGRITY ;;
	$GW_EXIT_UNAVAILABLE) _c=$EXIT_NETWORK ;;
	$GW_EXIT_LOCKED) _c=$EXIT_LOCK ;;
	*) _c=$EXIT_ERROR ;;
	esac
	feedback "firmware was not verified: ${GW_REASON:-gpufw failed}${GW_BAD:+ [$GW_BAD]}. amdgpu was not loaded." "strix-amdgpu firmware   (offline: strix-amdgpu firmware --from-dir DIR)"
	die $_c "firmware refused ($GW_WORD); amdgpu was not loaded" "strix-amdgpu firmware"
}

# fw_attach: the order, fixed. The device's set is verified (every file re-hashed); a missing or
# wrong file triggers one fetch, only when the network is up; the set is verified again; only
# then does the caller go on to load. The devd hook has just been told a device appeared, so it
# fetches first (a set that is already good fetches nothing). Anything else refuses.
fw_attach() {
	_fid=${HOOK_ID:-$HW_VENDOR:$HW_DEVICE}
	if [ -n "$HOOK" ]; then
		gpufw_call "$_fid" fetch --jsonl || fw_refuse
		gpufw_call "$_fid" verify --jsonl || fw_refuse
	elif ! gpufw_call "$_fid" verify --jsonl; then
		{ [ "$GW_RC" -eq "$GW_EXIT_FILES" ] && [ -n "$GW_BAD" ]; } || fw_refuse   # not a file problem (no set, a link): fetching cannot help
		if [ -z "$FETCHFLAG" ] || [ -n "$DRYRUN" ]; then
			fw_check_dir "$FWDIR" || :
			feedback "firmware in $FWDIR is missing or changed:${FW_DESC:- $GW_BAD}. amdgpu was not loaded." "strix-amdgpu firmware   (offline: strix-amdgpu firmware --from-dir DIR)"
			die $EXIT_INTEGRITY "firmware in $FWDIR is missing or changed:${FW_DESC:- $GW_BAD}" "strix-amdgpu firmware"
		fi
		if ! net_up; then
			feedback "firmware is missing or changed [$GW_BAD] and the network is not up, so it was not fetched. amdgpu was not loaded." "run again when the network is up, or: strix-amdgpu firmware --from-dir DIR"
			die $EXIT_NETWORK "no network (no-network); firmware not fetched; amdgpu was not loaded" "strix-amdgpu firmware --from-dir DIR"
		fi
		gpufw_call "$_fid" fetch --jsonl || fw_refuse
		gpufw_call "$_fid" verify --jsonl || fw_refuse
	fi
}
