/* SPDX-License-Identifier: BSD-2-Clause */
/* An integer object with one instruction that saves the floating-point state: saving state is not floating-point code,
   so the unguarded call next to it is still reported. */
int dc_scale_int(int v);

void save_state(void *area)
{
	__asm__ volatile("fxsave (%0)" : : "r"(area) : "memory");
}

int caller_state(int v)
{
	return dc_scale_int(v);
}
