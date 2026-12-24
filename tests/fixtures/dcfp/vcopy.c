/* SPDX-License-Identifier: BSD-2-Clause */
/* A 32-byte structure copy: on arm64 clang emits ldp q1, q0, [x1] and stp q1, q0, [x0]. That is vector code that needs a region
   around its caller, not the save or restore of state (which has the stack pointer as its base). */
struct s32 { long a[4]; };

void copy_struct(struct s32 *d, const struct s32 *s)
{
	*d = *s;
}
