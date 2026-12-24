/* SPDX-License-Identifier: BSD-2-Clause */
/* An integer function that calls the structure copy of vcopy.c outside a region. */
struct s32 { long a[4]; };
void copy_struct(struct s32 *d, const struct s32 *s);

void caller_vcopy(struct s32 *d, const struct s32 *s)
{
	copy_struct(d, s);
}
