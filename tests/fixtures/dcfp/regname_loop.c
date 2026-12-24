/* SPDX-License-Identifier: BSD-2-Clause */
/* A global integer function named s0 with a loop: its own branch prints <s0+0x8> in the operands. */
int dc_scale_int(int v);

int __attribute__((noinline)) s0(int n)
{
	int t = 0;

	while (n--)
		t += n;
	return t;
}

int caller_loop_s0(int v)
{
	return s0(v) + dc_scale_int(v);
}
