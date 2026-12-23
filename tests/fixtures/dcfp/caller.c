/* SPDX-License-Identifier: BSD-2-Clause */
/* Integer-only caller: built without FP, as dcn35_resource.c is. */
void dc_fpu_begin(const char *name, int line);
void dc_fpu_end(const char *name, int line);
int dc_scale_int(int v);
int dc_other_int(int v);
int dc_third_int(int v);

#define DC_FP_START() dc_fpu_begin(__func__, __LINE__)
#define DC_FP_END() dc_fpu_end(__func__, __LINE__)

int guarded(int v)
{
	int r;

	DC_FP_START();
	r = dc_scale_int(v);
	DC_FP_END();
	return r;
}

__attribute__((noinline)) int unguarded(int v)
{
	return dc_scale_int(v) + 1;
}

int tail_unguarded(int v)
{
	return dc_scale_int(v);
}

int early_return(int v, int c)
{
	int r;

	DC_FP_START();
	if (c) {
		DC_FP_END();
		return 0;
	}
	r = dc_scale_int(v);
	DC_FP_END();
	return r;
}

int one_path_unguarded(int v, int c)
{
	int r;

	if (c)
		DC_FP_START();
	r = dc_scale_int(v);
	if (c)
		DC_FP_END();
	return r;
}

int bit_test_guarded(int v)
{
	int r;

	DC_FP_START();
	if (v & 4)
		r = dc_scale_int(v);
	else
		r = 1;
	DC_FP_END();
	return r;
}

int switch_guarded(int v)
{
	int r;

	DC_FP_START();
	switch (v) {
	case 0: r = dc_scale_int(v + 0); break;
	case 1: r = dc_other_int(v + 1); break;
	case 2: r = dc_third_int(v + 2); break;
	case 3: r = dc_scale_int(v + 3); break;
	case 4: r = dc_other_int(v + 4); break;
	case 5: r = dc_third_int(v + 5); break;
	case 6: r = dc_other_int(v + 6); break;
	default: r = 0; break;
	}
	DC_FP_END();
	return r;
}

int bit_branch_late_guard(int v)
{
	int r = 0;

	if (v & 8) {
		DC_FP_START();
		r = dc_scale_int(v);
		DC_FP_END();
	}
	return r;
}

int switch_unguarded(int v)
{
	switch (v) {
	case 0: return dc_scale_int(v + 0) * 2;
	case 1: return dc_other_int(v + 1) * 3;
	case 2: return dc_third_int(v + 2) * 4;
	case 3: return dc_scale_int(v + 3) * 5;
	case 4: return dc_other_int(v + 4) * 6;
	case 5: return dc_third_int(v + 5) * 7;
	case 6: return dc_other_int(v + 6) * 8;
	default: return 0;
	}
}

int bit_branch_unguarded(int v)
{
	if (__builtin_expect(v & 8, 0))
		return dc_scale_int(v) + 1;
	return 0;
}

int outer_of_unguarded(int v)
{
	return unguarded(v) * 2;
}
