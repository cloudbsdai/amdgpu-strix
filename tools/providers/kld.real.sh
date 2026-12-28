# shellcheck shell=sh
# kld provider (real): kldload the verified amdgpu module and what it depends on.
# It does not trust its caller: it refuses unless the device table matches the GPU, every
# firmware file verifies and the kernel is the one the module was installed for. If a load
# step fails, everything this run loaded is unloaded again. A summary of what will be loaded
# is printed first; with --dry-run it is all that happens.
# SPDX-License-Identifier: BSD-2-Clause

# the load order: dependencies first; the state lists the modules install placed.
# The kernel finds a dependency only among modules already loaded (or in linker.hints,
# which /boot/modules does not have), so each module comes after what it requires:
# dmabuf requires nothing of ours; drm provides drmn (version 2) and requires dmabuf;
# ttm requires drmn and dmabuf; amdgpu requires all three. tests/test-kmod-deps.sh
# checks this order against the modules' own dependency records.
kld_order() {
	_have=$(st_get kmod_files)
	for _m in dmabuf drm ttm amdgpu; do
		case " $_have " in *" $_m "*) printf '%s\n' "$_m" ;; esac
	done
}

kld_refuse() { # kld_refuse MESSAGE NEXT
	feedback "$1. Nothing was loaded." "$2"
	die 3 "$1" "$2"
}

# kld_check: the three conditions, each its own refusal
kld_check() {
	command -v pm_wait >/dev/null 2>&1 && pm_wait   # a bad panel wait is refused before anything loads
	[ -n "$HW_CHIP" ] && [ -n "$(chip_field "$HW_CHIP" fwset)" ] || kld_refuse "this GPU is not in the supported-device table" "this package supports the Radeon 890M only"
	[ "$HW_CHIP" = "$(st_get chip)" ] || kld_refuse "the GPU is not the one the driver was installed for ($(st_get chip))" "strix-amdgpu install"
	kernel_key
	[ "$(st_get kernel_arch)" = "$K_ARCH" ] && [ "$(st_get kernel_k)" = "$K_K" ] && [ "$(st_get kernel_ident)" = "$K_IDENT" ] || kld_refuse "the kernel ident differs from the one the module was built for ($(st_get kernel_ident) to $K_IDENT)" "strix-amdgpu install"
	fw_check_dir "$FWDIR" || kld_refuse "firmware is not verified:$FW_DESC" "strix-amdgpu firmware"
	for _m in $(kld_order); do
		_f=$(kmod_dir)/$_m.ko
		[ -f "$_f" ] && [ ! -L "$_f" ] || kld_refuse "module $_m.ko is missing from $(kmod_dir)" "strix-amdgpu install"
		[ "$(sha_of "$_f")" = "$(st_get "sha256_$_m")" ] || kld_refuse "module $_m.ko differs from what install verified" "strix-amdgpu install"
	done
	[ -n "$(kld_order)" ] || kld_refuse "no module is recorded for this install" "strix-amdgpu install"
	[ -n "$DRYRUN" ] || kld_env_check
}

# kld_env_check: a loader tunable only counts when the running kernel has it in its
# environment, so each name in the install's loader.conf.d file is read back with kenv(1)
# and must equal the staged value; a mask that was staged after the boot is not in force
# and the driver would load with its defaults.
kld_env_check() {
	loader_matches || kld_refuse "loader settings missing or changed since install" "strix-amdgpu install"
	while IFS='=' read -r _k _v; do
		case $_k in ''|'#'*) continue ;; esac
		_v=${_v#\"}; _v=${_v%\"}
		_got=$(kenv -q "$_k" 2>/dev/null) || _got=
		[ "$_got" = "$_v" ] || kld_refuse "the kernel environment has $_k=${_got:-(unset)}, the install needs $_v" "boot with $LOADERCONF in place, then run: strix-amdgpu load"
	done <<EOF
$RECORDED
EOF
}

kld_summary() {
	say "load plan (nothing is loaded yet):"
	say "  device:   $CHIP_NAME $HW_VENDOR:$HW_DEVICE ($CHIP_TARGET target)"
	say "  kernel:   $K_ARCH $K_K ($K_IDENT), module matches"
	say "  firmware: $(man_files | wc -l | tr -d ' ') files verified in $FWDIR (revision $(man_revision))"
	for _m in $(kld_order); do say "  module:   $(kmod_dir)/$_m.ko sha256 $(sha_of "$(kmod_dir)/$_m.ko")"; done
	if [ -f "$LOADERCONF" ]; then say "  tunables: $(grep -v '^#' "$LOADERCONF" | tr -d '"' | tr '\n' ' ')(loader.conf.d; read at boot)"; fi
}

kld_loaded() { kldstat -qn "$1" 2>/dev/null || kldstat -qm "$1" 2>/dev/null; }

kld_load() {
	kld_check
	kld_summary
	if [ -n "$DRYRUN" ]; then
		# the same decisions as a real load, nothing executed
		if kld_loaded amdgpu; then say "dry run: amdgpu is already loaded; would load nothing"; return 0; fi
		_would=; _skip=
		for _m in $(kld_order); do
			if kld_loaded "$_m"; then _skip="$_skip $_m"; else _would="$_would $_m"; fi
		done
		[ -z "$_skip" ] || say "dry run: already loaded, skipped:$_skip"
		say "dry run: would kldload${_would:- nothing}"
		return 0
	fi
	if kld_loaded amdgpu; then note "amdgpu is already loaded"; return 0; fi
	_done=
	for _m in $(kld_order); do
		_f=$(kmod_dir)/$_m.ko
		if kld_loaded "$_m"; then continue; fi
		if _e=$(kldload "$_f" 2>&1); then
			_done="$_m $_done"
		else
			say "kldload $_m failed: $_e" >&2
			for _u in $_done; do kldunload "$_u" 2>/dev/null || say "could not unload $_u again; it is still loaded" >&2; done
			return 1
		fi
	done
	return 0
}
