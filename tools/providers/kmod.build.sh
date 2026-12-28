# shellcheck shell=sh
# kmod provider (real): produces amdgpu.ko and the modules it needs (drm, ttm, dmabuf) for
# the RUNNING kernel, from a published prebuilt archive that matches this kernel exactly,
# or by building the pinned drm-kmod source with the overlay patches against the kernel
# source tree. CURRENT has no stable kernel interface, so nothing else is accepted.
#
# Contract with the tool: kmod_build SRCDIR OUT ARCH K IDENT
#   SRCDIR  an unpacked source archive (it holds src/sys), or empty to use the local tree
#   OUT     where amdgpu.ko goes; drm.ko, ttm.ko, dmabuf.ko and build.json go beside it
# Every refusal is one message and one next step, through die.
# SPDX-License-Identifier: BSD-2-Clause

kmod_dir() { printf '%s\n' "$R/boot/modules"; }

KB_MODS="amdgpu drm ttm dmabuf"
# the toolchain is the base system's; only the harness may point it elsewhere
kb_bin() { if test_harness && [ -n "${STRIX_TOOLBIN:-}" ]; then printf '%s\n' "$STRIX_TOOLBIN"; else printf '%s\n' /usr/bin; fi; }

# kb_sys_ok SYSDIR K ARCH: is SYSDIR the kernel source this running kernel came from (by
# version number), with the build files the pinned drm-kmod needs? Sets KB_WHY when not.
KB_WHY=
kb_sys_ok() {
	KB_WHY=
	[ -f "$1/sys/param.h" ] || { KB_WHY="$1 has no sys/param.h"; return 1; }
	_v=$(sed -n 's/^#define[[:space:]]*__FreeBSD_version[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$1/sys/param.h" | sed -n 1p)
	[ "$_v" = "$2" ] || { KB_WHY="$1 is version ${_v:-unknown}, the running kernel is $2"; return 1; }
	[ -d "$1/compat/linuxkpi/common" ] || { KB_WHY="$1 has no compat/linuxkpi"; return 1; }
	grep -q 'LINUXKPI_GENSRCS' "$1/conf/kmod.mk" 2>/dev/null || { KB_WHY="$1/conf/kmod.mk is too old for the pinned drm-kmod (no LINUXKPI_GENSRCS)"; return 1; }
	[ -d "$1/$3" ] || { KB_WHY="$1 has no $3 directory"; return 1; }
	return 0
}

# kmod_src_local K: is the kernel source already on this machine and the right one?
KB_LOCAL_SYS=
kmod_src_local() {
	KB_LOCAL_SYS=
	_s=${STRIX_SRC:-/usr/src}/sys
	kb_sys_ok "$_s" "$K_K" "$K_ARCH" || return 1
	KB_LOCAL_SYS=$_s
	return 0
}

# json for the record: kb_json_mod NAME FILE
kb_json_mod() { printf '{"name":%s,"size":%s,"sha256":%s}' "$(jstr "$1")" "$(size_of "$2")" "$(jstr "$(sha_of "$2")")"; }

# kb_record OUTDIR HOW [JOBS]: write build.json next to the modules. Versions are a
# string plus integer major, minor and patch.
kb_record() {
	_od=$1; _how=$2
	{
		printf '{"schema":1,"package":%s,"how":%s,"kernel":{"arch":%s,"k":%s,"ident":%s},' "$(jver)" "$(jstr "$_how")" "$(jstr "$K_ARCH")" "$K_K" "$(jstr "$K_IDENT")"
		printf '"drm_kmod":{"tag":%s,"version":%s,"sha256":%s},' "$(jstr "$(pin tag)")" "$(jverstr "$(pin version)")" "$(jstr "$(pin sha256)")"
		printf '"linker":"LLD","jobs":%s,"modules":[' "${3:-0}"
		_f=1
		for _m in $KB_MODS; do
			printf '%s' "$([ $_f = 1 ] || printf ,)"; kb_json_mod "$_m.ko" "$_od/$_m.ko"; _f=0
		done
		printf ']}\n'
	} > "$_od/build.json"
}

# kb_gnu_ld FILE: does the module carry a mark of GNU ld or gold? (such a module will not unload)
KB_GNU_MARKS='.note.gnu.gold-version|GNU ld|GNU gold'
kb_gnu_ld() { grep -aqE -- "$KB_GNU_MARKS" "$1"; }
# kb_lld FILE [LOG]: was the module linked by LLD, and not by GNU ld? A GNU mark refuses it. The
# older LLD writes "Linker: LLD" into the module; LLD 21 writes nothing (the base system's own
# modules carry no mark either), so its proof is the build record LOG: a link line of ld.lld
# whose output is this module. For prebuilt modules the matching signed index row
# must supply linker=lld21 after the archive name if a mark is absent.
kb_lld() {
	kb_gnu_ld "$1" && return 1
	grep -aq 'Linker: LLD' "$1" && return 0
	if [ $# -lt 2 ]; then
		[ "$_index_signed" = yes ] && [ "$_linker" = linker=lld21 ]
		return
	fi
	_kn=${1##*/}
	grep -Eq -- "^([^ ]*/)?ld\.lld .* -o ([^ ]*/)?${_kn}(\.full)? " "$2" 2>/dev/null
}

# ---- the prebuilt path -----------------------------------------------------
# STRIX_PREBUILT_URL names a directory (https:// or file://) with an "index" file whose lines are
#   module ARCH K IDENT SIZE SHA256 FILE
# and the FILE archives (tar, the four modules). An exact match on arch, K and ident is used
# instead of a build; a match whose size or sha256 differs is refused, never skipped.
# Authenticity: sha256 values in the index prove the archive is the one the index names, not that
# the index is ours. So the index must come with index.sig, an openssl sha256 signature over it,
# checked against the public key the package carries (share/strix-amdgpu/prebuilt.pub). The packaged
# key wins: STRIX_PREBUILT_PUBKEY names another one only for a package that carries none, or with
# STRIX_PREBUILT_PUBKEY_OVERRIDE=1. A missing signature, a wrong one, a missing or
# unusable key and a missing openssl are all refused (exit 4). With no key at all the check cannot
# run, and that is refused too, unless the operator says so on purpose with
# STRIX_PREBUILT_ALLOW_UNSIGNED=1 (the console then says the index is unverified). Firmware is not
# affected: it is always checked against the manifest's sha256.
# Returns 0 when OUT and its siblings were filled, 1 when nothing matched.
kb_pubkey() { # the key to verify with: the packaged one wins; an operator key is used only when the
	# package carries none, or with STRIX_PREBUILT_PUBKEY_OVERRIDE=1 (said on the console)
	if [ -f "$SHARE/prebuilt.pub" ]; then
		if [ -n "${STRIX_PREBUILT_PUBKEY:-}" ] && [ "${STRIX_PREBUILT_PUBKEY_OVERRIDE:-}" = 1 ]; then
			say "WARNING: verifying the prebuilt index with $STRIX_PREBUILT_PUBKEY instead of the packaged key (STRIX_PREBUILT_PUBKEY_OVERRIDE=1)" >&2
			printf '%s\n' "$STRIX_PREBUILT_PUBKEY"; return 0
		fi
		printf '%s\n' "$SHARE/prebuilt.pub"; return 0
	fi
	[ -z "${STRIX_PREBUILT_PUBKEY:-}" ] || printf '%s\n' "$STRIX_PREBUILT_PUBKEY"
}
# kb_index URL: fetch the index into $WORK/pre/index and verify its signature.
# 1: no index; dies (4) when the index cannot be verified.
kb_index() {
	_index_signed=no
	fetch_url "$1/index" "$WORK/pre/index" 65536 || return 1
	_kp=$(kb_pubkey)
	if [ -z "$_kp" ]; then
		[ "${STRIX_PREBUILT_ALLOW_UNSIGNED:-}" = 1 ] || { rm -f "$WORK/pre/index"; die 4 "the prebuilt index at $1 cannot be verified: this package carries no public key (prebuilt.pub) and STRIX_PREBUILT_PUBKEY is not set; refused" "name the signing key in STRIX_PREBUILT_PUBKEY, or unset STRIX_PREBUILT_URL to build from source (STRIX_PREBUILT_ALLOW_UNSIGNED=1 accepts an unverified index on purpose)"; }
		say "WARNING: the prebuilt index at $1 is NOT verified (STRIX_PREBUILT_ALLOW_UNSIGNED=1)" >&2
		return 0
	fi
	_ossl=openssl; if test_harness && [ -n "${STRIX_OPENSSL:-}" ]; then _ossl=$STRIX_OPENSSL; fi   # a harness may name a missing openssl
	command -v "$_ossl" >/dev/null 2>&1 || die 4 "the prebuilt index must be verified and openssl is not installed; refused" "install openssl, or unset STRIX_PREBUILT_URL to build from source"
	fetch_url "$1/index.sig" "$WORK/pre/index.sig" 4096 || die 4 "the prebuilt index at $1 has no signature (index.sig); refused" "unset STRIX_PREBUILT_URL to build from source"
	"$_ossl" dgst -sha256 -verify "$_kp" -signature "$WORK/pre/index.sig" "$WORK/pre/index" >/dev/null 2>&1 || { rm -f "$WORK/pre/index"; die 4 "the prebuilt index at $1 failed its signature check; refused" "unset STRIX_PREBUILT_URL to build from source, or report that the source serves a changed index"; }
	_index_signed=yes
	return 0
}
kb_prebuilt() { # kb_prebuilt OUTDIR
	_pod=$1
	_pu=${STRIX_PREBUILT_URL:-$(pin prebuilt-url)}
	[ -n "$_pu" ] || return 1
	case $_pu in https://*|file://*) ;; *) die 2 "STRIX_PREBUILT_URL must start with https:// or file:// (got '$_pu')" "unset STRIX_PREBUILT_URL or give a plain URL" ;; esac
	_pu=${_pu%/}
	mkdir -p "$WORK/pre"
	kb_index "$_pu" || { say "no prebuilt index at $_pu; building from source" >&2; return 1; }
	_l=$(awk -v a="$K_ARCH" -v k="$K_K" -v i="$K_IDENT" '$1=="module" && $2==a && $3==k && $4==i {print; exit}' "$WORK/pre/index")
	[ -n "$_l" ] || { say "no prebuilt modules for $K_ARCH kernel $K_K ($K_IDENT); building from source" >&2; return 1; }
	set -- $_l
	_sz=$5; _sh=$6; _fn=$7; _linker=
	[ "$#" -ne 8 ] || _linker=$8
	printf '%s\n' "$_fn" | grep -Eq '^[A-Za-z0-9._+-]+$' && printf '%s\n' "$_sz" | grep -Eq '^[0-9]+$' && printf '%s\n' "$_sh" | grep -Eq '^[0-9a-f]{64}$' || die 4 "the prebuilt index has a malformed line; refused" "unset STRIX_PREBUILT_URL to build from source"
	_rc=0; fetch_url "$_pu/$_fn" "$WORK/pre/$_fn" "$_sz" || _rc=$?
	if [ $_rc -ne 0 ]; then
		_big=$(size_of "$WORK/pre/$_fn" 2>/dev/null || echo 0)
		if [ "$_rc" -gt 128 ] || [ "$_big" -gt "$_sz" ] 2>/dev/null; then rm -f "$WORK/pre/$_fn"; die 4 "the prebuilt modules $_fn are larger than the published $_sz bytes; refused" "unset STRIX_PREBUILT_URL to build from source"; fi
		die 5 "cannot fetch the prebuilt modules $_fn from $_pu" "check the network, or unset STRIX_PREBUILT_URL to build from source"
	fi
	[ "$(size_of "$WORK/pre/$_fn")" = "$_sz" ] && [ "$(sha_of "$WORK/pre/$_fn")" = "$_sh" ] || die 4 "the prebuilt modules $_fn failed their size or sha256 check; refused" "unset STRIX_PREBUILT_URL to build from source, or report that the source is not serving the published file"
	archive_listing_ok "$WORK/pre/$_fn" || die 4 "the prebuilt archive lists unsafe names ($ARCHIVE_WHY); refused" "unset STRIX_PREBUILT_URL to build from source"
	_names=$(tar -tf "$WORK/pre/$_fn" 2>/dev/null | sort | tr '\n' ' ')
	[ "$_names" = "amdgpu.ko dmabuf.ko drm.ko ttm.ko " ] || die 4 "the prebuilt archive does not hold exactly amdgpu.ko, drm.ko, ttm.ko and dmabuf.ko; refused" "unset STRIX_PREBUILT_URL to build from source"
	mkdir -p "$_pod" && tar -xf "$WORK/pre/$_fn" -C "$_pod" --no-same-owner 2>/dev/null || die 4 "the prebuilt archive does not unpack; refused" "run again"
	for _m in $KB_MODS; do
		[ -f "$_pod/$_m.ko" ] && ! [ -L "$_pod/$_m.ko" ] && kb_lld "$_pod/$_m.ko" || die 4 "prebuilt $_m.ko is missing or was not linked by LLD; refused" "unset STRIX_PREBUILT_URL to build from source"
	done
	kb_record "$_pod" prebuilt 0
	say "using the prebuilt modules for $K_ARCH kernel $K_K ($K_IDENT), sha256 verified" >&2
	return 0
}

# ---- the build path --------------------------------------------------------
kb_tools() {
	_b=$(kb_bin)
	for _t in make cc ld.lld objcopy patch; do
		[ -x "$_b/$_t" ] || die 3 "$_b/$_t is missing; the module build needs the base compiler, linker and make" "install the base system's development set (FreeBSD-clang, FreeBSD-lld, FreeBSD-toolchain), then run again"
	done
	"$_b/ld.lld" --version 2>/dev/null | grep -q 'LLD' || die 3 "$_b/ld.lld does not report LLD" "restore the base linker, then run again"
	command -v tar >/dev/null 2>&1 || die 3 "tar is missing" "install the base system's tar"
}

kb_space() { # kb_space DIR: refuse early when the disk cannot hold a build
	_need=${STRIX_MIN_FREE_MB:-6144}
	printf '%s\n' "$_need" | grep -Eq '^[0-9]+$' || die 2 "STRIX_MIN_FREE_MB must be a number of megabytes" "unset STRIX_MIN_FREE_MB"
	_free=$(df -k "$1" 2>/dev/null | awk 'NR==2 {print int($4/1024)}')
	[ -n "$_free" ] || die 1 "cannot read the free space of $1" "check that $1 exists"
	[ "$_free" -ge "$_need" ] || die 1 "only ${_free} MB are free in $1 and the build needs ${_need} MB" "free space, or set TMPDIR to a larger disk, then run again"
}

KB_J=1
kb_jobs() {
	_n=$(sysctl -n hw.ncpu 2>/dev/null)
	printf '%s\n' "$_n" | grep -Eq '^[0-9]+$' || _n=2
	_j=$((_n / 2)); [ $_j -ge 1 ] || _j=1
	if [ -n "${STRIX_JOBS:-}" ]; then
		printf '%s\n' "$STRIX_JOBS" | grep -Eq '^[0-9]{1,4}$' && [ "$STRIX_JOBS" -ge 1 ] || die 2 "STRIX_JOBS must be a number of 1 or more" "unset STRIX_JOBS"
		_j=$STRIX_JOBS
	fi
	KB_J=$_j
}

kb_fetch_drm() { # kb_fetch_drm DIR: sets KB_TREE
	_tag=$(pin tag); _size=$(pin size); _sha=$(pin sha256); _u=$(pin url)
	printf '%s\n' "$_tag" | grep -Eq '^[A-Za-z0-9._-]+$' && printf '%s\n' "$_size" | grep -Eq '^[0-9]+$' && printf '%s\n' "$_sha" | grep -Eq '^[0-9a-f]{64}$' && [ -n "$_u" ] || die 1 "build.pins is missing the drm-kmod pin" "reinstall the package"
	_u=$(printf '%s\n' "$_u" | sed "s|@TAG@|$_tag|g")
	[ -z "${STRIX_DRM_URL:-}" ] || _u=$STRIX_DRM_URL
	case $_u in https://*|file://*) ;; *) die 2 "the drm-kmod URL must start with https:// or file:// (got '$_u')" "unset STRIX_DRM_URL" ;; esac
	_rc=0
	fetch_url "$_u" "$1/drm-kmod.tar.gz" "$_size" || _rc=$?
	if [ $_rc -ne 0 ]; then
		_big=$(size_of "$1/drm-kmod.tar.gz" 2>/dev/null || echo 0)
		if [ "$_rc" -gt 128 ] || [ "$_big" -gt "$_size" ] 2>/dev/null; then rm -f "$1/drm-kmod.tar.gz"; die 4 "the drm-kmod archive is larger than the pinned $_size bytes; refused" "run again; if it repeats the source is not serving the pinned $_tag"; fi
		rm -f "$1/drm-kmod.tar.gz"
		die 5 "cannot fetch the drm-kmod source ($_tag) from $_u" "connect to the network, or download it elsewhere and run again with STRIX_DRM_URL=file:///path/to/the/archive"
	fi
	[ "$(size_of "$1/drm-kmod.tar.gz")" = "$_size" ] && [ "$(sha_of "$1/drm-kmod.tar.gz")" = "$_sha" ] || { rm -f "$1/drm-kmod.tar.gz"; die 4 "the drm-kmod archive failed its size or sha256 check; refused" "run again; if it repeats the source is not serving the pinned $_tag"; }
	archive_listing_ok "$1/drm-kmod.tar.gz" || die 4 "the drm-kmod archive lists unsafe names ($ARCHIVE_WHY); refused" "report this; the source is not serving the pinned $_tag"
	mkdir -p "$1/tree" && tar -xzf "$1/drm-kmod.tar.gz" -C "$1/tree" --no-same-owner 2>/dev/null || die 1 "the drm-kmod archive does not unpack (is the disk full?)" "free space, then run again"
	rm -f "$1/drm-kmod.tar.gz"
	KB_TREE=$(find "$1/tree" -mindepth 1 -maxdepth 1 -type d | sed -n 1p)
	[ -n "$KB_TREE" ] && [ -f "$KB_TREE/Makefile" ] || die 4 "the drm-kmod archive has no source tree; refused" "report this"
}

kb_patch() { # kb_patch TREE ARCH: the overlay series, in order, each checked first
	_ser=$SHARE/patches/series
	[ -r "$_ser" ] || die 1 "the overlay patch series is missing at $_ser" "reinstall the package"
	_march=$2; [ "$2" = arm64 ] && _march=aarch64
	while read -r _pf _pl _pa; do
		case $_pf in ''|'#'*) continue ;; esac
		printf '%s\n' "$_pf" | grep -Eq '^[A-Za-z0-9._+-]+$' && printf '%s\n' "$_pl" | grep -Eq '^[0-9]$' || die 1 "the overlay series has a malformed line" "reinstall the package"
		if [ "$_pa" != all ]; then
			case " $(printf '%s' "$_pa" | tr ',' ' ') " in *" $_march "*) ;; *) continue ;; esac
		fi
		_p=$SHARE/patches/$_pf
		[ -f "$_p" ] || die 1 "overlay patch $_pf is missing" "reinstall the package"
		( cd "$1" && "$(kb_bin)/patch" -s -N --dry-run -p"$_pl" < "$_p" >/dev/null 2>&1 ) || die 3 "overlay patch $_pf does not apply to the pinned drm-kmod source" "report this; the overlay and the pin are out of step"
		( cd "$1" && "$(kb_bin)/patch" -s -N -E -p"$_pl" < "$_p" >/dev/null 2>&1 ) || die 1 "overlay patch $_pf failed part way" "run again from a clean work directory"
	done < "$_ser"
}

kmod_build() { # kmod_build SRCDIR OUT ARCH K IDENT
	_src=$1; _out=$2; _od=$(dirname "$2")
	mkdir -p "$_od" 2>/dev/null || die 1 "cannot create $_od" "check permissions and free space"
	[ -d "$WORK" ] || die 1 "no work directory" "run the tool again"
	if kb_prebuilt "$_od"; then
		[ -f "$_out" ] || die 1 "the prebuilt archive did not provide amdgpu.ko" "run again"
		return 0
	fi
	kb_tools
	if [ -n "$_src" ]; then _sys=$_src/src/sys; else _sys=$KB_LOCAL_SYS; [ -n "$_sys" ] || { kmod_src_local || true; _sys=$KB_LOCAL_SYS; }; fi
	[ -n "$_sys" ] || die 3 "no kernel source for $K_ARCH kernel $K_K ($K_IDENT): /usr/src is absent or a different version" "put the FreeBSD source for this exact kernel in /usr/src (src.txz of this build), or use a release that has a prebuilt module for it"
	kb_sys_ok "$_sys" "$K_K" "$K_ARCH" || die 3 "the kernel source does not match this kernel: $KB_WHY" "get src.txz for kernel $K_K ($K_IDENT) and unpack it into /usr/src, then run again"
	kb_space "$WORK"
	kb_jobs; _j=$KB_J
	kb_fetch_drm "$WORK"
	kb_patch "$KB_TREE" "$K_ARCH"
	_b=$(kb_bin)
	_log=${STRIX_BUILD_LOG:-$_od/build.log}
	_obj=$WORK/obj; mkdir -p "$_obj"
	say "building amdgpu for $K_ARCH kernel $K_K ($K_IDENT) with -j$_j; this takes a while" >&2
	# Reproducible: the work directory is random, so the paths it holds are mapped to fixed ones in
	# everything the compiler embeds (__FILE__, assert text, debug info). Two builds of the same
	# tree then give the same bytes.
	case "$KB_TREE$_obj$_sys" in *[!A-Za-z0-9._/+-]*) die 2 "the build paths contain characters outside A-Za-z0-9._/+-" "set TMPDIR to a plain path" ;; esac
	_cc="$_b/cc -ffile-prefix-map=$KB_TREE=/drm-kmod -ffile-prefix-map=$_obj=/obj -ffile-prefix-map=$_sys=/sys -fdebug-prefix-map=$KB_TREE=/drm-kmod -fdebug-prefix-map=$_obj=/obj -fdebug-prefix-map=$_sys=/sys"
	kb_make() { env PATH="$_b:/bin:$PATH" LC_ALL=C TZ=UTC LD=ld.lld OBJCOPY="$_b/objcopy" MAKEOBJDIRPREFIX="$_obj" "$_b/make" SYSDIR="$_sys" CC="$_cc" WITHOUT_CTF=yes DEBUG_FLAGS= KMODS="dmabuf ttm drm amd" "$@"; }
	( cd "$KB_TREE" && kb_make obj && kb_make -j"$_j" all ) > "$_log" 2>&1
	_rc=$?
	if [ $_rc -ne 0 ]; then
		if grep -q 'No space left on device' "$_log"; then
			die 1 "the build ran out of disk space (log: $_log)" "free space, or set TMPDIR to a larger disk, then run again"
		fi
		tail -n 12 "$_log" >&2
		die 1 "the module build failed (exit $_rc; log: $_log)" "read the last lines above, then run again; nothing was installed"
	fi
	for _m in $KB_MODS; do
		_f=$(find "$_obj" -type f -name "$_m.ko" | sed -n 1p)
		[ -n "$_f" ] || die 1 "the build finished but made no $_m.ko (log: $_log)" "report this with the log"
		cp "$_f" "$_od/$_m.ko" || die 1 "cannot stage $_m.ko in $_od" "free space, then run again"
		kb_lld "$_od/$_m.ko" "$_log" || die 3 "$_m.ko was not linked by LLD (it carries a GNU ld mark, or neither 'Linker: LLD' nor an ld.lld link line in $_log shows LLD); such a module will not unload" "make /usr/bin come first in PATH and use the base linker, then run again"
	done
	kb_record "$_od" built "$_j"
}

# kmod_need_src: must the tool download a source archive? Not when the kernel source is
# already here and matches, or when a published prebuilt module matches this kernel.
kmod_need_src() {
	kmod_src_local && return 1
	_pu=${STRIX_PREBUILT_URL:-$(pin prebuilt-url)}
	if [ -n "$_pu" ]; then
		case $_pu in https://*|file://*) ;; *) return 0 ;; esac
		mkdir -p "$WORK/pre"
		if kb_index "${_pu%/}"; then
			awk -v a="$K_ARCH" -v k="$K_K" -v i="$K_IDENT" '$1=="module" && $2==a && $3==k && $4==i {f=1} END{exit !f}' "$WORK/pre/index" && return 1
		fi
	fi
	return 0
}
