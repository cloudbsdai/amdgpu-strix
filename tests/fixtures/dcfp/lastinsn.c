/* SPDX-License-Identifier: BSD-2-Clause */
/* fpa_local and fpb_local: two five-byte floating-point functions in one section, eight bytes apart.
   lastcall: a function that ends in a jmp to fpa_local with nothing after it in its section, so the relocation
   field is in the last instruction of the function (a local label: the relocation is against the section, addend
   -4). A resolver that guessed the length of that last instruction would land on fpb_local instead. */
__asm__(".section .text.fp,\"ax\"\nfpa_local:\n\tcvtsi2ss %edi, %xmm0\n\tret\n\t.balign 8\nfpb_local:\n\tcvtsi2ss %edi, %xmm0\n\tret\n"
        ".section .text.lastcall,\"ax\"\n.globl lastcall\nlastcall:\n\tjmp fpa_local\n");
