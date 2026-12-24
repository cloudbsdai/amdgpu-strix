/* SPDX-License-Identifier: BSD-2-Clause */
/* An integer function whose name is also an arm64 register name (s0): the call to it must not make the caller look like
   floating-point code, or the real call to dc_scale_int below would go unreported. */
int dc_scale_int(int v);

int __attribute__((noinline)) s0(int v)
{
	return v + 1;
}

int caller_s0(int v)
{
	return s0(v) + dc_scale_int(v);
}
