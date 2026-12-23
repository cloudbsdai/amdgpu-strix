# dcfp_scan_unit.py: unit tests of the relocation resolution in tools/lib/dcfp_scan.py on a written-out
# disassembly (llvm-objdump -d with the raw bytes) and relocation list; no compiler, no objects.
# SPDX-License-Identifier: BSD-2-Clause
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
_SPEC = importlib.util.spec_from_file_location("dcfp_scan", os.path.join(HERE, "..", "..", "tools", "lib", "dcfp_scan.py"))
S = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(S)

TINY_BYTES = 5          # cvtsi2ss %edi, %xmm0 (4 bytes) and retq (1 byte)
LAST_JMP_BYTES = 5      # jmp rel32: the relocation field is its last 4 bytes
RELOC_FIELD_OFFSET = 1
PCREL_ADDEND = -4
IMM_ADDEND = -8         # an instruction with a trailing 32-bit immediate
IMM_FIELD_TO_END = 8

DISASM = """x.o:\tfile format elf64-x86-64

Disassembly of section .text.tiny:

0000000000000000 <tiny_local>:
       0: f3 0f 2a c7                  \tcvtsi2ss\t%edi, %xmm0
       4: c3                           \tretq

Disassembly of section .text.last:

0000000000000000 <lastcall>:
       0: e9 00 00 00 00               \tjmp\t0x5 <lastcall+0x5>

Disassembly of section .text.imm:

0000000000000000 <immuse>:
       0: 81 3d 00 00 00 00 78 56 34 12\tcmpl\t$0x12345678, (%rip)
"""

fails = 0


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

relocs = {".text.last": [(RELOC_FIELD_OFFSET, "R_X86_64_PLT32", ".text.tiny", PCREL_ADDEND)],
          ".text.imm": [(2, "R_X86_64_PC32", ".text.tiny", IMM_ADDEND)]}
S.attach_relocs(obj, relocs)
last = by["lastcall"]
check("the field of the last instruction is 4 bytes from its end",
      S._field_to_end(last, last.insns[0], RELOC_FIELD_OFFSET), 4)
check("a relocation in the last instruction resolves its callee", last.insns[0].sym, "tiny_local")
imm = by["immuse"]
check("a trailing immediate puts the field 8 bytes from the end",
      S._field_to_end(imm, imm.insns[0], 2), IMM_FIELD_TO_END)
check("the address taken by that instruction is the function it names", by["tiny_local"].addr_taken, True)
check("a relocation outside any instruction has no adjustment", S._field_to_end(None, None, 0), 0)
check("an adjustment of 4 lands on the function start", S._resolve(obj, ".text.tiny", PCREL_ADDEND, 4), "tiny_local")

sys.exit(1 if fails else 0)
