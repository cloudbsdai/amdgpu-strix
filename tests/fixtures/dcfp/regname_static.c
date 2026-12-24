/* SPDX-License-Identifier: BSD-2-Clause */
/* A static integer function named like an arm64 register (s0): the call to it must not make the object look like
   floating-point code, or the real call to dc_scale_int is not reported. */
int dc_scale_int(int v);

static int __attribute__((noinline)) s0(int v)
{
	return v + 1;
}

int caller_static_s0(int v)
{
	return s0(v) + dc_scale_int(v);
}
