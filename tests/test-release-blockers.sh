#!/bin/sh
# test-release-blockers.sh [BUILDDIR]: the release blockers, each with a positive and a
# negative test: bounded lock loops, crashed-taker recovery, real providers by default,
# nothing test-only in the payload, start times independent of TZ and locale, the
# Makefile contract, neutral docs. Scratch is BUILDDIR/tmp. Not for root.
set -u
PATH=$PATH:/sbin:/usr/sbin:/usr/local/bin
SRC=$(cd "$(dirname "$0")/.." && pwd)
BUILD=$(cd "${STRIX_BUILD:-${1:-$SRC/build}}" && pwd) || exit 2
[ "$(id -u)" != 0 ] || { echo "run the tests as a normal user, not root" >&2; exit 2; }
FX=$SRC/tests/fixtures
ARCH=$(sh "$SRC/tools/arch.sh") || exit 2
STAGE=$BUILD/stage/usr/local
SERVER=$BUILD/server
TOOL=$STAGE/sbin/strix-amdgpu
T=$BUILD/tmp/rb.$$
mkdir -p "${T:?}/tmp"
trap 'chmod -R u+w "${T:?}" 2>/dev/null; rm -rf "${T:?}"' EXIT
export TMPDIR=$T/tmp
sed -e "s/^ARCH=.*/ARCH=$ARCH/" "$FX/kernel-match.txt" > "$T/kernel-match.txt"
sed -e "s/^ARCH=.*/ARCH=$ARCH/" "$FX/kernel-newk.txt" > "$T/kernel-newk.txt"
PASS=0 FAILN=0 N=0
t() { _d=$1; shift; if "$@"; then PASS=$((PASS + 1)); else FAILN=$((FAILN + 1)); echo "FAIL: $_d"; echo "      rc=${RC:-} out: $(printf '%s' "${OUT:-}" | head -c 600 | tr '\n' '|')"; fi; }
has() { printf '%s\n' "$OUT" | grep -qF -- "$1"; }
hasnt() { ! has "$1"; }
rc() { [ "$RC" = "$1" ]; }
exists() { [ -e "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
same() { [ "$1" = "$2" ]; }
# the test harness: scratch root, saved hardware, test providers (the only way to select one)
HARN="STRIX_TEST_HARNESS=1 STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_PCI=fixture STRIX_PCI_FILE=$FX/pci-strix.txt STRIX_PROVIDER_KERNEL=fixture STRIX_KERNEL_FILE=$T/kernel-match.txt STRIX_PROVIDER_ID=fixture STRIX_UID=0 STRIX_URL=file://$SERVER STRIX_CONSOLE=$T/console"
MOCKS="STRIX_PROVIDER_KMOD=mock STRIX_PROVIDER_KLD=dryrun STRIX_PROVIDER_PANEL=mock"
XENV=
newroot() { N=$((N + 1)); ROOT=$T/r$N; mkdir -p "$ROOT"; XENV=; : > "$T/console"; }
run() { OUT=$(env $HARN $MOCKS $XENV STRIX_ROOT=$ROOT timeout 40 "$TOOL" "$@" 2>&1); RC=$?; }
runreal() { OUT=$(env $HARN $XENV STRIX_ROOT=$ROOT timeout 40 "$TOOL" "$@" 2>&1); RC=$?; }
canon_start() { LC_ALL=C TZ=UTC ps -o lstart= -p "$1" | sed 's/^ *//'; }
S=var/db/strix-amdgpu

echo "== 1. lock loops are bounded and fail closed"
newroot; mkdir -p "$ROOT/$S/lock"; sleep 0 & D=$!; wait $D; printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
chmod 555 "$ROOT/$S"
run install --files-only
chmod 755 "$ROOT/$S"
t "stale lock, read-only state dir: the run ends (not killed by the timeout)" test "$RC" != 124
t "stale lock, read-only state dir: refused (1)" rc 1
t "stale lock, read-only state dir: names the state dir" has "$S"
t "stale lock, read-only state dir: gives the next step" has "next:"
newroot; mkdir -p "$ROOT/$S/lock"; sleep 0 & D=$!; wait $D; printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
run install --files-only
t "positive: the same stale lock on a writable state dir is recovered" rc 0
# the record cannot be written: drive lock_take with a failing lock_record
newroot; mkdir -p "$ROOT/$S"
OUT=$(env STRIX_ROOT=$ROOT timeout 40 sh -c "PROG=t; LIBEXEC=$STAGE/libexec/strix-amdgpu; SHARE=$STAGE/share/strix-amdgpu; . \$LIBEXEC/lib.sh; lock_record() { return 1; }; lock_take 0" 2>&1); RC=$?
t "lock record cannot be written: the run ends (not killed by the timeout)" test "$RC" != 124
t "lock record cannot be written: refused (1)" rc 1
t "lock record cannot be written: says so" has "lock record"
t "lock record cannot be written: no half lock is left behind" absent "$ROOT/$S/lock"
newroot; mkdir -p "$ROOT/$S"
OUT=$(env STRIX_ROOT=$ROOT timeout 40 sh -c "PROG=t; LIBEXEC=$STAGE/libexec/strix-amdgpu; SHARE=$STAGE/share/strix-amdgpu; . \$LIBEXEC/lib.sh; lock_take 0 && echo took" 2>&1); RC=$?
t "positive: lock_take on a clean state dir takes the lock" has took

echo "== 2. a taker that crashed mid-takeover does not wedge the lock"
newroot; mkdir -p "$ROOT/$S/lock" "$ROOT/$S/lock.take"; sleep 0 & D=$!; wait $D
printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock.take/pid"
run install --files-only
t "dead taker (pid gone): the mutex is recovered at once" rc 0
t "dead taker: no lock or mutex left behind" absent "$ROOT/$S/lock.take"
newroot; mkdir -p "$ROOT/$S/lock" "$ROOT/$S/lock.take"; sleep 0 & D=$!; wait $D; sleep 60 & LP=$!
printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
printf '%s\n%s\n' $LP "Mon Jan  1 00:00:00 2001" > "$ROOT/$S/lock.take/pid"
run install --files-only
t "taker pid reused by another process: the mutex is recovered" rc 0
kill $LP 2>/dev/null; wait $LP 2>/dev/null
newroot; mkdir -p "$ROOT/$S/lock" "$ROOT/$S/lock.take"; sleep 0 & D=$!; wait $D; sleep 60 & LP=$!
printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
printf '%s\n%s\n' $LP "$(canon_start $LP)" > "$ROOT/$S/lock.take/pid"
run install --files-only
t "live taker: the run gives up after a bounded wait (6), not killed by the timeout" rc 6
t "live taker: says another run is working on the lock" has "lock"
t "live taker: its mutex is untouched" exists "$ROOT/$S/lock.take"
kill $LP 2>/dev/null; wait $LP 2>/dev/null

echo "== 3. real providers are the defaults; test providers only in the harness"
newroot; OUT=$(env STRIX_ROOT=$ROOT STRIX_PROVIDER_KMOD=mock "$TOOL" version 2>&1); RC=$?
t "a test provider outside the harness is refused (2)" rc 2
t "the refusal says it is for tests" has "test"
newroot; OUT=$(env STRIX_ROOT=$ROOT STRIX_PROVIDER_PATH=$SRC/tests/providers "$TOOL" version 2>&1); RC=$?
t "a provider search path outside the harness is refused (2)" rc 2
OUT=$(env STRIX_TEST_HARNESS=1 STRIX_PROVIDER_KMOD=mock STRIX_PROVIDER_PATH=$SRC/tests/providers timeout 40 sh -c "id() { echo 0; }; PROG=t; LIBEXEC=$STAGE/libexec/strix-amdgpu; SHARE=$STAGE/share/strix-amdgpu; . \$LIBEXEC/lib.sh; load_provider kmod build" 2>&1); RC=$?
t "the harness as root without a scratch root is refused (2)" rc 2
newroot; OUT=$(env STRIX_TEST_HARNESS=1 STRIX_ROOT=$ROOT STRIX_PROVIDER_PATH=$SRC/tests/providers STRIX_PROVIDER_KMOD=mock "$TOOL" version 2>&1); RC=$?
t "positive: the harness with a scratch root accepts a test provider" rc 0
newroot; XENV="STRIX_KERNEL_FILE=$T/kernel-newk.txt"; runreal install
t "default module provider (no prebuilt module): refuses (3)" rc 3
t "default module provider: says what is missing" has "not available yet"
t "default module provider: nothing was installed" absent "$ROOT/boot"
newroot; runreal install; runreal load
t "default kld provider: load refuses (3)" rc 3
t "default kld provider: says the loader is not written" has "not implemented"
t "default kld provider: does not claim a lit panel" hasnt "panel is lit"
t "default kld provider: does not claim a dry run" hasnt "dry run"
newroot; runreal install; XENV="STRIX_PROVIDER_KLD=dryrun"; runreal load
t "default panel provider: load refuses (3)" rc 3
t "default panel provider: says the panel check is not written" has "not implemented"
t "default panel provider: does not claim a lit panel" hasnt "panel is lit"

OUT=$(env STRIX_ROOT=$ROOT STRIX_PROVIDER_PCI=fixture STRIX_PROVIDER_PATH=$SRC/tests/providers "$TOOL" version 2>&1); RC=$?
t "several test selectors outside the harness: one message names every one" has "STRIX_PROVIDER_PATH STRIX_PROVIDER_PCI"
mkdir -p "$T/sp ace"; cp "$SRC/tests/providers/kmod.mock.sh" "$T/sp ace/"
OUT=$(env STRIX_TEST_HARNESS=1 STRIX_ROOT=$ROOT STRIX_PROVIDER_PATH="$T/sp ace" STRIX_PROVIDER_KMOD=mock "$TOOL" version 2>&1); RC=$?
t "positive: a provider directory with a space in its name is searched" rc 0
OUT=$(env STRIX_TEST_HARNESS=1 STRIX_ROOT=$ROOT STRIX_PROVIDER_PATH="$T/sp ace" STRIX_PROVIDER_KLD=dryrun "$TOOL" version 2>&1); RC=$?
t "a name absent from a directory with a space is refused (2)" rc 2
newroot; runreal install; runreal load
t "the kld refusal does not claim a file is missing" hasnt "is missing"
newroot; XENV="STRIX_KERNEL_FILE=$T/kernel-newk.txt"; runreal install
t "the module refusal says nothing was installed and the next step" has "no module was built or installed"
t "the module refusal names a next step" has "next:"
t "make help and the README say make test is not for root" test "$(grep -c 'normal user' "$SRC/README.md")" -gt 0 -a "$(cd "$SRC" && bmake -s help | grep -c 'normal user')" -gt 0
# a slow ps must not let a second run remove a live taker's mutex
mkdir -p "$T/psbin"; printf '#!/bin/sh\nsleep 2\nexec /bin/ps "$@"\n' > "$T/psbin/ps"; chmod 755 "$T/psbin/ps"
newroot; mkdir -p "$ROOT/$S/lock"; sleep 0 & D=$!; wait $D; printf '%s\n%s\n' $D "$(canon_start $$)" > "$ROOT/$S/lock/pid"
( XENV="PATH=$T/psbin:$PATH"; run install --files-only ) &
sleep 1
OUT=$(env $HARN $MOCKS STRIX_ROOT=$ROOT timeout 40 "$TOOL" install --files-only 2>&1); RC=$?
wait
t "a slow first taker keeps its mutex: the second run does not take it over, and both end (0 or 6)" test "$RC" = 0 -o "$RC" = 6
t "the lock is never left behind" absent "$ROOT/$S/lock.take"

echo "== 4. nothing test-only ships"
bad=$(cd "$STAGE" && find . -type f \( -name '*.mock.sh' -o -name '*.fixture.sh' -o -name '*.dryrun.sh' -o -name '*.slow.sh' -o -name '*.record.sh' -o -name 'pci-*.txt' -o -name 'kernel-*.txt' \))
t "the stage holds no mock, fixture or test provider: $bad" same "$bad" ""
bad=$(tar -tf "$SERVER"/strix-amdgpu-*.tar | grep -E '\.(mock|fixture|dryrun|slow|record)\.sh$|/(pci|kernel)-[a-z0-9]*\.txt$')
t "the dist archive holds no mock, fixture or test provider: $bad" same "$bad" ""
bad=$(sed -n '/^@ARCHIVE_LIB@/p' "$SERVER/install.sh")
t "the generated installer is complete" same "$bad" ""
t "positive: the stage holds the real providers" test -f "$STAGE/libexec/strix-amdgpu/providers/kld.real.sh" -a -f "$STAGE/libexec/strix-amdgpu/providers/kmod.build.sh" -a -f "$STAGE/libexec/strix-amdgpu/providers/panel.dmesg.sh" -a -f "$STAGE/libexec/strix-amdgpu/providers/pci.pciconf.sh"
for mk in bmake gmake; do
	command -v $mk >/dev/null 2>&1 || continue
	D=$T/dest-$mk
	(cd "$SRC" && env STRIX_ROOT= $mk -s install DESTDIR="$D" >/dev/null 2>&1)
	bad=$(cd "$D" 2>/dev/null && find . -type f \( -name '*.mock.sh' -o -name '*.fixture.sh' -o -name '*.dryrun.sh' -o -name '*.slow.sh' -o -name '*.record.sh' \))
	t "$mk install puts no mock or fixture in the tree: $bad" same "$bad" ""
	t "positive: $mk install did install the real providers" test -f "$D/usr/local/libexec/strix-amdgpu/providers/kld.real.sh"
done

echo "== 5. process start time does not depend on TZ or locale"
newroot; sleep 60 & LP=$!; mkdir -p "$ROOT/$S/lock"; printf '%s\n%s\n' $LP "$(canon_start $LP)" > "$ROOT/$S/lock/pid"
XENV="TZ=Asia/Tokyo LC_ALL=de_DE.UTF-8"; run install --files-only
t "live holder recorded under UTC/C, run under another TZ and locale: still refused (6)" rc 6
t "the live holder's lock is untouched" same "$(sed -n 1p "$ROOT/$S/lock/pid")" "$LP"
kill $LP 2>/dev/null; wait $LP 2>/dev/null
newroot; sleep 60 & LP=$!; mkdir -p "$ROOT/$S/lock"; printf '%s\n%s\n' $LP "Mon Jan  1 00:00:00 2001" > "$ROOT/$S/lock/pid"
XENV="TZ=Asia/Tokyo"; run install --files-only
t "positive: a different recorded start time is still judged stale" rc 0
kill $LP 2>/dev/null; wait $LP 2>/dev/null

echo "== 6. no no-op target"
for mk in bmake gmake; do
	command -v $mk >/dev/null 2>&1 || continue
	OUT=$(cd "$SRC" && $mk -s help 2>&1); RC=$?
	t "$mk help does not list configure" hasnt "configure"
	t "positive: $mk help still lists build and test" has "make test"
	OUT=$(cd "$SRC" && $mk -s configure 2>&1); RC=$?
	t "$mk: there is no configure target" test "$RC" != 0
done
t "the Makefile declares CONFIGURE = none" grep -q '^CONFIGURE = none' "$SRC/Makefile"

echo "== 7. docs are neutral"
OUT=$(cd "$SRC" && grep -niE 'jenkins|fleet|freedev|/home/|track|#[0-9]{3,}' README.md man/strix-amdgpu.8 tools/README.md docs/README.md overlay/README.md); RC=$?
t "no internal names, home paths or ticket numbers in the user-facing docs" test -z "$OUT"
t "positive: the README names a neutral build host" grep -q 'FreeBSD amd64 build host' "$SRC/README.md"

echo
echo "release blockers: passed $PASS, failed $FAILN"
[ "$FAILN" = 0 ]
