// A value handed back from a function whose result is a long double is converted to
// that type and left on the x87 stack, whatever kind it started as (6.8.6.4p3,
// 3.2.3).
long double from_int(int x) { return x * 10; }
long double from_var(int x) { int y = x * 10; return y; }
long double from_double(double d) { return d; }
long double from_float(float f) { return f * 2.0f; }
long double from_long_double(long double x) { return x + 0.25L; }
long double from_char(char c) { return c; }
int main(void) {
	if ((int)from_int(3) != 30) return 1;
	if ((int)from_var(4) != 40) return 2;
	if ((int)from_double(2.5) != 2) return 3;
	if ((int)from_float(1.5f) != 3) return 4;
	if (from_long_double(1.5L) != 1.75L) return 5;
	if ((int)from_char('A') != 65) return 6;
	if (from_int(3) != 30.0L) return 7;
	return 0;
}
