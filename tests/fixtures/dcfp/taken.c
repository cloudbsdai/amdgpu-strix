int (*take(void))(int);
int pad_before(int v) { return v + 1; }
__attribute__((noinline)) static int fpfn(int v) { return (int)(v * 1.5f); }
int (*take(void))(int) { return fpfn; }
