# dcfp_scan_unit.py: unit tests of the relocation resolution in tools/lib/dcfp_scan.py on a written-out
# disassembly (llvm-objdump -d with the raw bytes) and relocation list; no compiler, no objects.
# SPDX-License-Identifier: BSD-2-Clause
import ast
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_SPEC = importlib.util.spec_from_file_location("dcfp_scan", os.path.join(HERE, "..", "..", "tools", "lib", "dcfp_scan.py"))
S = importlib.util.module_from_spec(_SPEC)
with open(os.path.join(HERE, "..", "..", "tools", "lib", "dcfp_scan.py"), encoding="utf-8") as _fh:
    SCAN_SOURCE = _fh.read()
_SPEC.loader.exec_module(S)

TINY_BYTES = 5          # cvtsi2ss %edi, %xmm0 (4 bytes) and retq (1 byte)
LAST_JMP_BYTES = 5      # jmp rel32: the relocation field is its last 4 bytes
RELOC_FIELD_OFFSET = 1
PCREL_ADDEND = -4
IMM_ADDEND = -8         # an instruction with a trailing 32-bit immediate
IMM_FIELD_TO_END = 8

TINY_OFFSET = 0x20      # the target function does not start its section, and a decoy of another section sits at the same offset
DISASM = """x.o:\tfile format elf64-x86-64

Disassembly of section .text.tiny:

0000000000000020 <tiny_local>:
      20: f3 0f 2a c7                  \tcvtsi2ss\t%edi, %xmm0
      24: c3                           \tretq

Disassembly of section .text.decoy:

0000000000000020 <decoy_local>:
      20: c3                           \tretq

Disassembly of section .text.last:

0000000000000040 <lastcall>:
      40: e9 00 00 00 00               \tjmp\t0x45 <lastcall+0x5>

Disassembly of section .text.imm:

0000000000000060 <immuse>:
      60: 81 3d 00 00 00 00 78 56 34 12\tcmpl\t$0x12345678, (%rip)
"""
NO_RAW_BYTES = """x.o:\tfile format elf64-x86-64

Disassembly of section .text:

0000000000000000 <f>:
       0:\tretq
"""

fails = 0


def raises(fn):
    try:
        fn()
    except ValueError:
        return True
    return False


def check(name, got, want):
    global fails
    if got == want:
        print("ok   %s" % name)
    else:
        print("FAIL %s (got %r, want %r)" % (name, got, want))
        fails += 1


obj = S.parse_disassembly("x.o", DISASM)
S.index_names(obj)
by = dict((f.name, f) for f in obj.funcs)
check("the raw bytes do not become the mnemonic", by["lastcall"].insns[0].mnem, "jmp")
check("an instruction's length is its raw bytes", getattr(by["lastcall"].insns[0], "length", None), LAST_JMP_BYTES)
check("the last instruction ends the function exactly (no fifteen-byte guess)", S._extent(by["tiny_local"]), TINY_BYTES)
check("a disassembly line with no raw bytes is refused with a ValueError", raises(lambda: S.parse_disassembly("x.o", NO_RAW_BYTES)), True)
check("the instruction kinds are the constants the call graph uses", (S.INSN_CALL, S.INSN_JUMP, S.INSN_COND, S.INSN_RET, S.KIND_CALL, S.KIND_TAIL), ("call", "jump", "cond", "ret", "call", "tail"))
# a kind is compared by its constant (INSN_CALL, KIND_TAIL ...), never by its text: no comparison in dcfp_scan.py has a
# kind string as an operand (other strings, such as a diagnostic or a mnemonic table, are not looked at)
KIND_TEXTS = ("call", "jump", "cond", "ret", "tail")
bare = [n.lineno for n in ast.walk(ast.parse(SCAN_SOURCE)) if isinstance(n, ast.Compare)
        for o in [n.left] + n.comparators for c in ast.walk(o) if isinstance(c, ast.Constant) and c.value in KIND_TEXTS]
# the check sees a kind inside a tuple or a set as well, and an unrelated literal outside a comparison is left alone
probe = ast.parse('x = "call"\nif k in ("jump", "ret"):\n    pass\ny = k == "tail"\nz = "cannot resolve call"')
seen = sorted(c.value for n in ast.walk(probe) if isinstance(n, ast.Compare)
              for o in [n.left] + n.comparators for c in ast.walk(o) if isinstance(c, ast.Constant) and c.value in KIND_TEXTS)
check("the comparison check sees tuples and ignores other literals", seen, ["jump", "ret", "tail"])
check("no comparison in dcfp_scan.py names a kind by its text", bare, [])
check("a symbol note in the operands is not a register", (S.is_fp(S.ARCH_AARCH64, "bl", "0x30 <s0>"), S.is_fp(S.ARCH_AARCH64, "cbnz", "w9, 0x8 <s0+0x8>"), S.is_fp(S.ARCH_AARCH64, "fmul", "s0, s1, s2")), (False, False, True))
STATE_MNEMS = ("fxsave", "fxsave64", "fxrstor", "fxrstor64", "fnsave", "frstor", "fnstenv", "fldenv", "fnstcw", "fldcw", "fnstsw", "stmxcsr", "ldmxcsr", "xsave", "xrstor")
check("saving or loading the floating-point state is not floating-point code", [m for m in STATE_MNEMS if S.is_fp(S.ARCH_X86_64, m, "(%rax)")], [])
X, A = S.ARCH_X86_64, S.ARCH_AARCH64
check("the x87 constants are floating point", [S.is_fp(X, m, "") for m in ("fld1", "fldl2e", "fldl2t", "fldlg2", "fldln2", "fldz", "fldpi")], [True] * 7)
check("an instruction that changes the floating-point state is floating-point code: it is reported outside a region", [m for m in ("fninit", "fnclex", "emms", "vzeroupper", "vzeroall") if not S.is_fp(X, m, "")], [])
check("reading or writing FPCR or FPSR is state handling, not floating-point code", [S.is_fp(A, "mrs", "x0, FPCR"), S.is_fp(A, "msr", "FPSR, x1"), S.is_fp(A, "mrs", "x0, fpcr")], [False, False, False])
check("a push, a pop and a save of callee-saved registers through the stack pointer are state handling", [S.is_fp(A, "stp", "d8, d9, [sp, #16]!"), S.is_fp(A, "ldp", "d8, d9, [sp], #32"), S.is_fp(A, "stp", "q0, q1, [sp, #-32]!"), S.is_fp(A, "stp", "d8, d9, [sp, #32]"), S.is_fp(A, "stp", "d10, d11, [sp, #32]"), S.is_fp(A, "ldp", "d14, d15, [sp, #48]")], [False, False, False, False, False, False])
check("a pair of other vector registers at an offset of the stack pointer is a copy of data (two locals)", [S.is_fp(A, "ldp", "q1, q0, [sp, #16]"), S.is_fp(A, "stp", "q1, q0, [sp, #48]"), S.is_fp(A, "stp", "q0, q1, [sp, #32]"), S.is_fp(A, "ldp", "d8, d0, [sp, #16]"), S.is_fp(A, "stp", "q8, q9, [sp, #32]"), S.is_fp(A, "ldp", "q10, q11, [sp, #16]")], [True, True, True, True, True, True])
check("a pair of vector registers copied through another base is vector code", [S.is_fp(A, "ldp", "q1, q0, [x1]"), S.is_fp(A, "stp", "q1, q0, [x0]"), S.is_fp(A, "ldp", "q0, q1, [x1, #32]")], [True, True, True])
check("an SME2 predicate-as-counter register is SIMD, by its operand and by ptrue", [S.is_fp(A, "ptrue", "pn8.b"), S.is_fp(A, "whilelo", "pn8.b, x0, x1, vlx2"), S.is_fp(A, "ld1b", "{z0.b}, p0/z, [x0]"), S.is_fp(A, "cmp", "x0, x1")], [True, True, True, False])
check("setffr and a predicate spill or fill are SVE", [S.is_fp(A, "setffr", ""), S.is_fp(A, "str", "p4, [sp]"), S.is_fp(A, "ldr", "p4, [sp, #1, mul vl]"), S.is_fp(A, "str", "x4, [sp]")], [True, True, True, False])
check("a load of a vector register for use still is floating point", [S.is_fp(A, "ldr", "q0, [x0]"), S.is_fp(A, "fmul", "s0, s1, s2")], [True, True])
check("an SVE predicate is SIMD", [S.is_fp(A, "ptrue", "p0.s"), S.is_fp(A, "whilelo", "p1.b, x0, x1"), S.is_fp(A, "add", "x0, x1, x2")], [True, True, False])
check("the architecture is read from the right of the header: a path with the words in it", [S.object_arch("objs/file format x86-64/a.o:\tfile format elf64-littleaarch64\n\n"), S.object_arch("objs/file format elf64-littleaarch64/a.o:\tfile format elf64-x86-64\n")], [A, X])
check("an operation on floating-point data still is", [S.is_fp(S.ARCH_X86_64, m, o) for m, o in (("fadd", "%st(1)"), ("faddp", "%st, %st(1)"), ("addss", "%xmm0, %xmm1"), ("fmul", "%st, %st(2)"))], [True, True, True, True])
check("a call classifies as the call constant and a ret as the ret constant", (S.classify(S.ARCH_X86_64, "callq", "0x10 <f>")[0], S.classify(S.ARCH_X86_64, "retq", "")[0]), (S.INSN_CALL, S.INSN_RET))

JMP_FIELD = 0x40 + RELOC_FIELD_OFFSET
IMM_FIELD = 0x60 + 2
relocs = {".text.last": [(JMP_FIELD, "R_X86_64_PLT32", ".text.tiny", TINY_OFFSET + PCREL_ADDEND)],
          ".text.imm": [(IMM_FIELD, "R_X86_64_PC32", ".text.tiny", TINY_OFFSET + IMM_ADDEND)]}
S.attach_relocs(obj, relocs)
last = by["lastcall"]
check("the field of the last instruction is 4 bytes from its end",
      S._field_to_end(last, last.insns[0], JMP_FIELD), 4)
check("a relocation in the last instruction resolves its callee in the target section, not a decoy at the same offset", last.insns[0].sym, "tiny_local")
imm = by["immuse"]
check("a trailing immediate puts the field 8 bytes from the end",
      S._field_to_end(imm, imm.insns[0], IMM_FIELD), IMM_FIELD_TO_END)
check("the address taken by that instruction is the function it names", by["tiny_local"].addr_taken, True)
check("a relocation outside any instruction has no adjustment", S._field_to_end(None, None, 0), 0)
check("an adjustment of 4 lands on the function start", S._resolve(obj, ".text.tiny", TINY_OFFSET + PCREL_ADDEND, 4), "tiny_local")

sys.exit(1 if fails else 0)
