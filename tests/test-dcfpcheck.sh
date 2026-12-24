#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# test-dcfpcheck.sh - dcfpcheck on fixture objects with known floating-point
# entry inside and outside a DC_FP_START/DC_FP_END region, for amd64 and arm64.
# usage: test-dcfpcheck.sh   (needs clang, llvm-objdump, python3; scratch under TMPDIR)
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$here/..
tool=${DCFPCHECK:-$root/tools/dcfpcheck}
: "${TMPDIR:=$root/tmp}"
mkdir -p "$TMPDIR" || exit 1
d=$(mktemp -d "$TMPDIR/dcfptest.XXXXXX") || exit 1
trap 'rm -rf "$d"' EXIT
fail=0
VIOLATORS="unguarded tail_unguarded one_path_unguarded switch_unguarded bit_branch_unguarded"   # fixtures/dcfp/caller.c: they enter floating-point code unguarded
VIOLATING_FUNCTIONS=$(set -- $VIOLATORS; echo $#)
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
expect() { # name want-status cmd...
	n=$1; w=$2; shift 2
	"$@" >/dev/null 2>&1; r=$?
	if [ "$r" -eq "$w" ]; then ok "$n"; else bad "$n (got $r, want $w)"; fi
}
cflags="-O2 -ffreestanding -fno-stack-protector -fno-asynchronous-unwind-tables -c"
cc() { # cc TARGETARCH OUT SRC [extra flags]: one compile, with the flags every fixture shares
	_cct=$1; _ccout=$2; _ccsrc=$3; shift 3
	clang "--target=$_cct-unknown-freebsd16.0" $cflags "$@" -o "$_ccout" "$_ccsrc"
}
for a in amd64:x86_64:"-mno-sse -mno-mmx -msoft-float" arm64:aarch64:"-mgeneral-regs-only"; do
	arch=${a%%:*}; rest=${a#*:}; tgt=${rest%%:*}; nofp=${rest#*:}
	o=$d/$arch; mkdir -p "$o"
	cc "$tgt" "$o/fp.o" "$here/fixtures/dcfp/fp.c" || { bad "$arch compile fp.c"; continue; }
	cc "$tgt" "$o/caller.o" "$here/fixtures/dcfp/caller.c" $nofp || { bad "$arch compile caller.c"; continue; }
	"$tool" "$o" > "$d/$arch.txt" 2>&1; r=$?
	if [ "$r" -eq 2 ]; then ok "$arch fixtures exit 2"; else bad "$arch fixtures exit (got $r, want 2)"; fi
	for f in $VIOLATORS; do
		if grep -q " $f " "$d/$arch.txt"; then ok "$arch reports $f"; else bad "$arch misses $f"; fi
	done
	if grep -q " outer_of_unguarded " "$d/$arch.txt"; then bad "$arch reports the caller of a reported function"; else ok "$arch reports only the lowest crossing"; fi
	for f in guarded early_return bit_test_guarded switch_guarded bit_branch_late_guard; do
		if grep -q "^[a-z0-9]* *caller.o *$f " "$d/$arch.txt"; then bad "$arch wrongly reports $f"; else ok "$arch accepts $f"; fi
	done
	"$tool" --json "$o" > "$d/$arch.json" 2>/dev/null
	expect "$arch json matches the schema" 0 python3 -I "$here/py/validate.py" "$root/docs/schemas/dcfpcheck.schema.json" "$d/$arch.json"
	n=$(python3 -I -c 'import json,sys; print(len({v["function"] for v in json.load(open(sys.argv[1]))["violations"]}))' "$d/$arch.json")
	if [ "$n" = "$VIOLATING_FUNCTIONS" ]; then ok "$arch json lists $VIOLATING_FUNCTIONS violating functions"; else bad "$arch json violating functions $n, want $VIOLATING_FUNCTIONS"; fi
	printf '# audited entries\ncaller.o:unguarded:dc_scale_int checked by hand\n' > "$d/audit1.txt"
	printf 'caller.o:unguarded:dc_scale_int x\ncaller.o:tail_unguarded:dc_scale_int x\ncaller.o:one_path_unguarded:dc_scale_int x\ncaller.o:switch_unguarded:dc_scale_int x\ncaller.o:switch_unguarded:dc_other_int x\ncaller.o:switch_unguarded:dc_third_int x\ncaller.o:bit_branch_unguarded:dc_scale_int x\n' > "$d/audit3.txt"
	expect "$arch partial audit still exits 2" 2 "$tool" --audited "$d/audit1.txt" "$o"
	"$tool" --audited "$d/audit1.txt" "$o" > "$d/$arch.footer.txt" 2>&1
	if grep -q "add OBJECT:FUNCTION:CALLEE and the reason to tools/dcfp-audited.list" "$d/$arch.footer.txt"; then ok "$arch the table footer names the entry format"; else bad "$arch the table footer hint: $(tail -2 "$d/$arch.footer.txt")"; fi
	expect "$arch full audit exits 0" 0 "$tool" --audited "$d/audit3.txt" "$o"
	expect "$arch missing audit file" 1 "$tool" --audited "$d/none.txt" "$o"
	printf 'unguarded x\n' > "$d/audit-bare.txt"
	printf 'caller.o:unguarded x\n' > "$d/audit-nocallee.txt"
	expect "$arch an entry without the callee is refused" 1 "$tool" --audited "$d/audit-nocallee.txt" "$o"
	expect "$arch an audited name without an object is refused" 1 "$tool" --audited "$d/audit-bare.txt" "$o"
	printf 'caller.o:unguarded:dc_scale_int\n' > "$d/audit-noreason.txt"
	expect "$arch an entry without a reason is refused" 1 "$tool" --audited "$d/audit-noreason.txt" "$o"
	printf '*:unguarded:dc_scale_int x\n' > "$d/audit-any.txt"
	expect "$arch an audited entry for any object (*) is refused" 1 "$tool" --audited "$d/audit-any.txt" "$o"
	printf 'caller.o:unguarded:dc_scale_int x\n*:tail_unguarded:dc_scale_int x\n' > "$d/audit-mixed.txt"
	expect "$arch a * entry among exact entries is refused" 1 "$tool" --audited "$d/audit-mixed.txt" "$o"
	printf 'other.o:unguarded:dc_scale_int x\ncaller.o:tail_unguarded:dc_scale_int x\ncaller.o:one_path_unguarded:dc_scale_int x\ncaller.o:switch_unguarded:dc_scale_int x\ncaller.o:bit_branch_unguarded:dc_scale_int x\n' > "$d/audit-other.txt"
	expect "$arch an audit entry for another object does not waive" 2 "$tool" --audited "$d/audit-other.txt" "$o"
	printf 'caller.o:no_such_function:dc_scale_int x\ncaller.o:unguarded:dc_scale_int x\n' > "$d/audit-stale.txt"
	"$tool" --audited "$d/audit-stale.txt" "$o" > "$d/$arch.stale.txt" 2>&1
	if grep -q "caller.o:no_such_function:dc_scale_int matched no violation" "$d/$arch.stale.txt"; then ok "$arch an entry whose object was scanned and that matches nothing is noted"; else bad "$arch no note for a stale entry: $(cat "$d/$arch.stale.txt")"; fi
	if grep -q "correct it if the call still exists, leave it if the other architecture needs it" "$d/$arch.stale.txt"; then ok "$arch the stale note says to remove an obsolete entry and correct a mistyped one"; else bad "$arch the stale note wording: $(cat "$d/$arch.stale.txt")"; fi
	if grep -q "caller.o:unguarded:dc_scale_int matched no violation" "$d/$arch.stale.txt"; then bad "$arch a note for an entry that matched"; else ok "$arch an entry that matched is not noted"; fi
	"$tool" --audited "$d/audit-other.txt" "$o" > "$d/$arch.other.txt" 2>&1
	if grep -q "other.o:unguarded:dc_scale_int matched no violation" "$d/$arch.other.txt"; then bad "$arch a note for an object that was not scanned"; else ok "$arch an entry for an object that was not scanned is not noted"; fi
	printf 'caller.o:*:dc_scale_int x\n' > "$d/audit-fstar.txt"
	expect "$arch an audited function of * is refused" 1 "$tool" --audited "$d/audit-fstar.txt" "$o"
	printf 'caller.o:unguarded:* x\n' > "$d/audit-cstar.txt"
	expect "$arch an audited callee of * is refused" 1 "$tool" --audited "$d/audit-cstar.txt" "$o"
	printf 'caller.o:switch_unguarded:dc_scale_int x\n' > "$d/audit-onecallee.txt"
	"$tool" --audited "$d/audit-onecallee.txt" "$o" > "$d/$arch.onecallee.txt" 2>&1; rc1=$?
	unwaived=$(grep -Ev '^audited' "$d/$arch.onecallee.txt")
	if [ $rc1 -eq 2 ] && printf '%s\n' "$unwaived" | grep -Eq "^$arch +caller.o +switch_unguarded +dc_other_int " \
		&& ! printf '%s\n' "$unwaived" | grep -Eq "^$arch +caller.o +switch_unguarded +dc_scale_int " \
		&& grep -Eq "^audited +$arch +caller.o +switch_unguarded +dc_scale_int " "$d/$arch.onecallee.txt"; then
		ok "$arch a waiver covers its own callee only: another callee of the same function is still reported"
	else bad "$arch a waiver hid another callee, or none: rc=$rc1"; fi
	"$tool" --audited "$d/audit3.txt" "$o" > "$d/$arch.audited.txt" 2>&1
	for f in $VIOLATORS; do
		if grep -Eq "^audited +$arch +caller.o +$f " "$d/$arch.audited.txt"; then ok "$arch the table lists the waived $f"; else bad "$arch the table does not list the waived $f"; fi
	done
	expect "$arch only the guarded object passes" 0 "$tool" "$o/fp.o"
	rm -f "$o/caller.o"
	clang --target=$tgt-unknown-freebsd16.0 $cflags $nofp -o "$o/caller.o" -DONLY_GUARDED -x c - <<'SRC'
void dc_fpu_begin(const char *n, int l); void dc_fpu_end(const char *n, int l);
int dc_scale_int(int v);
int guarded_only(int v) { int r; dc_fpu_begin(__func__, __LINE__); r = dc_scale_int(v); dc_fpu_end(__func__, __LINE__); return r; }
SRC
	expect "$arch guarded-only caller exits 0" 0 "$tool" "$o"
done
# a static function whose address is taken with a PC-relative lea, in the own section (the relocation
# addend is -4 from the target): it is reached indirectly, not a root
for a in amd64:x86_64 arm64:aarch64; do
	arch=${a%%:*}; tgt=${a#*:}; o=$d/taken-$arch; mkdir -p "$o"
	cc "$tgt" "$o/taken.o" "$here/fixtures/dcfp/taken.c" -fPIE -ffunction-sections || { bad "$arch compile taken.c"; continue; }
	"$tool" --all "$o" > "$d/taken-$arch.txt" 2>&1
	if grep -Eq " fpfn +indirect " "$d/taken-$arch.txt"; then ok "$arch an address-taken static function is indirect"; else bad "$arch an address-taken static function is not indirect: $(cat "$d/taken-$arch.txt")"; fi
	if grep -Eq " fpctl +root " "$d/taken-$arch.txt"; then ok "$arch a static function nobody takes the address of is a root"; else bad "$arch the control function is not a root: $(cat "$d/taken-$arch.txt")"; fi
done
# amd64: the relocation addend is the distance from the field to the end of its instruction, negated: an
# instruction with a trailing 32-bit immediate has -8, not -4; the function it names is still indirect
o=$d/taken-imm; mkdir -p "$o"
if cc x86_64 "$o/taken_imm.o" "$here/fixtures/dcfp/taken_imm.c" -fPIE -ffunction-sections; then
	"$tool" --all "$o" > "$d/taken-imm.txt" 2>&1
	if grep -Eq " fpimm +indirect " "$d/taken-imm.txt"; then ok "amd64 a function named by an instruction with an immediate (addend -8) is indirect"; else bad "amd64 addend -8: fpimm is not indirect: $(cat "$d/taken-imm.txt")"; fi
	if grep -Eq " fpctl2 +root " "$d/taken-imm.txt"; then ok "amd64 addend -8: the unreferenced control stays a root"; else bad "amd64 addend -8: the control is not a root: $(cat "$d/taken-imm.txt")"; fi
else bad "amd64 compile taken_imm.c"; fi
# the last instruction of a function: its length is read from the disassembly, not guessed
o=$d/lastinsn; mkdir -p "$o"
if cc x86_64 "$o/l.o" "$here/fixtures/dcfp/lastinsn.c"; then
	"$tool" --all "$o" > "$d/lastinsn.txt" 2>&1
	if grep -Eq " fpa_local +ok " "$d/lastinsn.txt"; then ok "amd64 a jmp that ends its function names the function it jumps to"; else bad "amd64 last-instruction jmp: fpa_local is not called: $(cat "$d/lastinsn.txt")"; fi
	if grep -Eq " fpb_local +root " "$d/lastinsn.txt"; then ok "amd64 last-instruction jmp: the neighbour stays a root"; else bad "amd64 last-instruction jmp: fpb_local is not a root: $(cat "$d/lastinsn.txt")"; fi
else bad "amd64 compile lastinsn.c"; fi
expect "unit tests of the relocation resolution" 0 python3 -I -B "$here/py/dcfp_scan_unit.py"
# the shipped list names the object that defines each function (read from the built amdgpu objects), never *
AUDITED_LIST=$root/tools/dcfp-audited.list
if awk '$1 !~ /^#/ && NF && $1 ~ /\*/ { found = 1 } END { exit !found }' "$AUDITED_LIST"; then bad "the shipped audited list still waives by *"; else ok "the shipped audited list has no * entry"; fi
for e in dcn32_resource.o:dcn32_populate_dml_pipes_from_context:dcn20_populate_dml_pipes_from_context dcn32_resource_helpers.o:dcn32_determine_det_override:dcn32_allow_subvp_high_refresh_rate dml2_top_optimization.o:dml2_top_optimization_test_function_mcache:dml2_top_mcache_validate_admissability; do
	if awk -v e="$e" '$1 == e { found = 1 } END { exit !found }' "$AUDITED_LIST"; then ok "the shipped audited list has $e"; else bad "the shipped audited list lacks $e"; fi
done
if awk '$1 ~ /:dcn32_set_det_allocations:/ { found = 1 } END { exit !found }' "$AUDITED_LIST"; then bad "the shipped audited list still has the entry that matches nothing (dcn32_set_det_allocations)"; else ok "the shipped audited list has no entry that matches nothing"; fi
for e in dcn20_resource.o:dcn20_fast_validate_bw:dml_get_voltage_level dcn21_resource.o:dcn21_fast_validate_bw:dml_get_voltage_level dcn30_resource.o:dcn30_internal_validate_bw:dml_get_voltage_level dcn315_resource.o:dcn315_populate_dml_pipes_from_context:dcn_get_max_non_odm_pix_rate_100hz dcn31_resource.o:dcn31x_populate_dml_pipes_from_context:dcn20_populate_dml_pipes_from_context; do
	if awk -v e="$e" '$1 == e { found = 1 } END { exit !found }' "$AUDITED_LIST"; then ok "the shipped audited list has $e"; else bad "the shipped audited list lacks $e"; fi
done
expect "the shipped audited list is read without error (a refused entry would exit 1)" 0 "$tool" --audited "$AUDITED_LIST" "$d/amd64"
# an integer function that is named like an arm64 register is not floating-point code
o=$d/regname; mkdir -p "$o"
if cc aarch64 "$o/fp.o" "$here/fixtures/dcfp/fp.c" && cc aarch64 "$o/r.o" "$here/fixtures/dcfp/regname.c" -mgeneral-regs-only; then
	"$tool" "$o" > "$d/regname.txt" 2>&1; r=$?
	if [ "$r" -eq 2 ] && grep -Eq " caller_s0 +dc_scale_int " "$d/regname.txt"; then ok "arm64 a call to a function named s0 does not hide the unguarded call next to it"; else bad "arm64 register-like name (exit $r): $(cat "$d/regname.txt")"; fi
else bad "arm64 compile regname.c"; fi
for rn in regname_static:caller_static_s0 regname_loop:caller_loop_s0; do
	src=${rn%%:*}; fn=${rn#*:}; o=$d/$src; mkdir -p "$o"
	if cc aarch64 "$o/fp.o" "$here/fixtures/dcfp/fp.c" && cc aarch64 "$o/r.o" "$here/fixtures/dcfp/$src.c" -mgeneral-regs-only; then
		"$tool" "$o" > "$d/$src.txt" 2>&1; r=$?
		if [ "$r" -eq 2 ] && grep -Eq " $fn +dc_scale_int " "$d/$src.txt"; then ok "arm64 $src: a symbol named s0 in the operands does not hide the unguarded call"; else bad "arm64 $src (exit $r): $(head -3 "$d/$src.txt")"; fi
	else bad "arm64 compile $src.c"; fi
done
# saving the floating-point state is not floating-point code
o=$d/statesave; mkdir -p "$o"
if cc x86_64 "$o/fp.o" "$here/fixtures/dcfp/fp.c" && cc x86_64 "$o/s.o" "$here/fixtures/dcfp/statesave.c" -mno-sse -mno-mmx -msoft-float; then
	"$tool" "$o" > "$d/statesave.txt" 2>&1; r=$?
	if [ "$r" -eq 2 ] && grep -Eq " caller_state +dc_scale_int " "$d/statesave.txt"; then ok "amd64 an integer object with one fxsave still reports its unguarded call"; else bad "amd64 fxsave (exit $r): $(head -3 "$d/statesave.txt")"; fi
else bad "amd64 compile statesave.c"; fi
# the copy of a 32-byte structure is vector code, not state handling: its caller needs a region
o=$d/vcopy; mkdir -p "$o"
if cc aarch64 "$o/c.o" "$here/fixtures/dcfp/vcopy.c" && cc aarch64 "$o/k.o" "$here/fixtures/dcfp/vcopy_caller.c" -mgeneral-regs-only; then
	if ! llvm-objdump -d "$o/c.o" | grep -Eq 'ldp[[:space:]]+q'; then bad "arm64 vcopy.c did not compile to ldp q: the fixture no longer exercises the pair copy"
	fi
	"$tool" "$o" > "$d/vcopy.txt" 2>&1; r=$?
	if [ "$r" -eq 2 ] && grep -Eq " caller_vcopy +copy_struct " "$d/vcopy.txt"; then ok "arm64 the call of a 32-byte structure copy (ldp q, stp q through x1 and x0) is reported"; else bad "arm64 vcopy (exit $r): $(head -3 "$d/vcopy.txt")"; fi
else bad "arm64 compile vcopy.c"; fi
# a directory whose name holds the words "file format x86-64": the architecture is the object's, not the path's
o="$d/file format x86-64"; mkdir -p "$o"
if cc aarch64 "$o/fp.o" "$here/fixtures/dcfp/fp.c" && cc aarch64 "$o/caller.o" "$here/fixtures/dcfp/caller.c" -mgeneral-regs-only; then
	"$tool" "$o" > "$d/ffpath.txt" 2>&1; r=$?
	if [ "$r" -eq 2 ] && grep -q "^arm64 " "$d/ffpath.txt"; then ok "arm64 objects in a directory called 'file format x86-64' are read as arm64"; else bad "path with the header words (exit $r): $(head -3 "$d/ffpath.txt")"; fi
else bad "compile the objects for the path test"; fi
# a relative directory whose name starts with a dash is a path for objdump too
mkdir -p "$d/dashcwd/--json"
cc x86_64 "$d/dashcwd/--json/fp.o" "$here/fixtures/dcfp/fp.c" && cc x86_64 "$d/dashcwd/--json/caller.o" "$here/fixtures/dcfp/caller.c" -mno-sse -mno-mmx -msoft-float || bad "compile the dash-directory objects"
(cd "$d/dashcwd" && "$tool" -- --json > "$d/dash.txt" 2>&1); r=$?
if [ "$r" -eq 2 ] && grep -q " dc_scale_int " "$d/dash.txt"; then ok "a relative directory called --json is read as a path"; else bad "directory --json (exit $r): $(head -2 "$d/dash.txt")"; fi
# the manual says what indirect sees and what the audited list records
if tr '\n' ' ' < "$root/man/dcfpcheck.8" | grep -q "same object that defines it"; then ok "the manual says indirect sees only addresses taken in the same object"; else bad "the manual does not limit indirect to the same object"; fi
if tr '\n' ' ' < "$root/man/dcfpcheck.8" | grep -q "records the calls it waived"; then ok "the manual says what the audited list records"; else bad "the manual does not say what the audited list records"; fi
# two objects with one file name cannot be told apart by an audit entry: refused
mkdir -p "$d/dup/a" "$d/dup/b"
cc x86_64 "$d/dup/a/fp.o" "$here/fixtures/dcfp/fp.c" && cc x86_64 "$d/dup/a/caller.o" "$here/fixtures/dcfp/caller.c" -mno-sse -mno-mmx -msoft-float && cp "$d/dup/a/caller.o" "$d/dup/b/" || bad "compile the duplicate-name objects"
expect "two objects with the same name and an audit file: refused (1)" 1 "$tool" --audited "$d/audit1.txt" "$d/dup/a" "$d/dup/b"
"$tool" --audited "$d/audit1.txt" "$d/dup/a" "$d/dup/b" > "$d/dup.txt" 2>&1
if grep -q "caller.o" "$d/dup.txt" && grep -qi "same name" "$d/dup.txt"; then ok "the refusal names the object and says why"; else bad "duplicate-name refusal text: $(cat "$d/dup.txt")"; fi
# duplicates matter only to an audit entry that names the object, and one object given twice is one object
printf 'other.o:unguarded:dc_scale_int checked\n' > "$d/audit-other-name.txt"
"$tool" --audited "$d/audit-other-name.txt" "$d/dup/a" "$d/dup/b" > "$d/dup2.txt" 2>&1; r=$?
if [ "$r" -eq 2 ]; then ok "two objects with one name are scanned when no audit entry names them"; else bad "duplicate names no entry names (exit $r): $(head -3 "$d/dup2.txt")"; fi
"$tool" --audited "$d/audit1.txt" "$d/amd64" "$d/amd64" > "$d/twice.txt" 2>&1; r=$?
"$tool" --audited "$d/audit1.txt" "$d/amd64" > "$d/once.txt" 2>&1; r1=$?
if [ "$r" = "$r1" ] && cmp -s "$d/twice.txt" "$d/once.txt"; then ok "one directory given twice reports as when given once"; else bad "a directory given twice: exit $r, once $r1"; fi
# an unreadable directory is one line, not a traceback (root reads everything, so the test needs another user)
mkdir "$d/noread"; chmod 000 "$d/noread"
if [ "$(id -u)" -ne 0 ]; then
	"$tool" "$d/noread" > "$d/noread.txt" 2>&1; r=$?
	if [ "$r" -eq 1 ] && ! grep -q Traceback "$d/noread.txt" && grep -q "cannot read" "$d/noread.txt"; then ok "an unreadable directory is refused in one line (1)"; else bad "unreadable directory (exit $r): $(head -3 "$d/noread.txt")"; fi
fi
chmod 755 "$d/noread"
# --help says what the tool does and where to read more; a bad option points to it
"$tool" --help > "$d/help.txt" 2>&1; r=$?
for w in "--all" "--audited" "OBJECT:FUNCTION:CALLEE" "man dcfpcheck" "exit status"; do
	if grep -qF -- "$w" "$d/help.txt"; then ok "--help mentions $w"; else bad "--help lacks $w"; fi
done
"$tool" --nope "$d" > "$d/nope.txt" 2>&1
if grep -q -- "--help" "$d/nope.txt"; then ok "an unknown option points to --help"; else bad "unknown option text: $(cat "$d/nope.txt")"; fi
# the schema holds a waived violation to the same shape as a violation, and says what each list holds
python3 -I - "$d/amd64.json" "$d/badaudit.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
doc["audited"] = [{}]
json.dump(doc, open(sys.argv[2], "w"))
PY
expect "an empty waived violation does not match the schema" 1 python3 -I "$here/py/validate.py" "$root/docs/schemas/dcfpcheck.schema.json" "$d/badaudit.json"
expect "the schema describes the functions and audited lists" 0 python3 -I -c '
import json, sys
s = json.load(open(sys.argv[1]))["properties"]
sys.exit(0 if "description" in s["functions"] and "description" in s["audited"] else 1)' "$root/docs/schemas/dcfpcheck.schema.json"
# make dcfpcheck takes its values from the environment, never as shell text
PWN_JSON='$$(touch '$d'/make-pwn)'
PWN_OBJDIR='$$(touch '$d'/make-pwn2)'
make -C "$root" dcfpcheck OBJDIR="$d/amd64" JSON="$PWN_JSON" > /dev/null 2>&1
if [ -e "$d/make-pwn" ]; then bad "make dcfpcheck ran a command from JSON"; else ok "make dcfpcheck does not run text from JSON"; fi
make -C "$root" dcfpcheck OBJDIR="$PWN_OBJDIR" > /dev/null 2>&1
if [ -e "$d/make-pwn2" ]; then bad "make dcfpcheck ran a command from OBJDIR"; else ok "make dcfpcheck does not run text from OBJDIR"; fi
# an OBJDIR that looks like an option is a path, and not found: the check never passes without scanning
make -C "$root" dcfpcheck OBJDIR=--help > "$d/optdir.txt" 2>&1; r=$?
if [ "$r" -ne 0 ] && ! grep -q "^usage:" "$d/optdir.txt"; then ok "make dcfpcheck takes an OBJDIR that starts with a dash as a path"; else bad "make dcfpcheck OBJDIR=--help (exit $r): $(head -2 "$d/optdir.txt")"; fi
expect "the schema lists the statuses a function can have" 0 python3 -I -c '
import json, sys
s = json.load(open(sys.argv[1]))["properties"]["functions"]["items"]["properties"]["status"]
sys.exit(0 if sorted(s.get("enum", [])) == ["indirect", "ok", "root"] else 1)' "$root/docs/schemas/dcfpcheck.schema.json"
if "$tool" --help | grep -q "caller.o:unguarded:dc_scale_int"; then ok "--help shows an audit line"; else bad "--help has no audit line example"; fi
# the manual says what exit status 0 and 2 mean with an audited list, and what the ok status is
if grep -q "unwaived" "$root/man/dcfpcheck.8"; then ok "the manual speaks of unwaived violations"; else bad "the manual does not say unwaived"; fi
if grep -q '^\.It Li ok' "$root/man/dcfpcheck.8"; then ok "the manual defines the ok status"; else bad "the manual does not define the ok status"; fi
expect "no arguments" 1 "$tool"
expect "missing object" 1 "$tool" "$d/absent.o"
: > "$d/empty.o"
expect "not an object" 1 "$tool" "$d/empty.o"
expect "bad option" 1 "$tool" --nope "$d"
expect "bad arch value" 1 "$tool" --arch mips "$d"
[ $fail -eq 0 ] && echo "dcfpcheck tests passed" || echo "dcfpcheck tests failed"
exit $fail
