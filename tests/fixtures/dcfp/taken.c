/* SPDX-License-Identifier: BSD-2-Clause */
/* fpfn: a static floating-point function whose address is taken. fpctl: the control, never address-taken: a root. */
__attribute__((used, noinline)) static int fpctl(int v) { return (int)(v * 2.5f); }
__attribute__((noinline)) static int fpfn(int v) { return (int)(v * 1.5f); }
int (*take(void))(int) { return fpfn; }
