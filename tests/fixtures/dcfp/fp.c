/* SPDX-License-Identifier: BSD-2-Clause */
/* Floating-point code: built with the FP flags, as display_mode_lib.c is. */
int dc_scale_int(int v)
{
	double x = v;

	return (int)(x * 1.5 + 0.25);
}

int dc_other_int(int v)
{
	double x = v;

	return (int)(x / 3.0);
}

int dc_third_int(int v)
{
	double x = v;

	return (int)(x - 0.5);
}
