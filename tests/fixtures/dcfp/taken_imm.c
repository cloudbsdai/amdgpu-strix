/* SPDX-License-Identifier: BSD-2-Clause */
/* fpimm: a static floating-point function whose address is used by an instruction with a trailing
   32-bit immediate, so the relocation addend is -8, not -4. fpctl2: the control, never referenced. */
__attribute__((used, noinline)) static int fpctl2(int v) { return (int)(v * 2.5f); }
__attribute__((used, noinline)) static int fpimm(int v) { return (int)(v * 1.5f); }
__asm__(".text\n.globl probe_imm\nprobe_imm:\n\tcmpl $0x12345678, fpimm(%rip)\n\tret\n");
