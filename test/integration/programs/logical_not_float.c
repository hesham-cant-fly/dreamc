/* ! on a floating point value is true when the value is zero (6.5.3.3p5). The
   x86 backend tested %rax, which does not hold a floating point value, so every
   one of these came out wrong. */
int main(void) {
	double zero = 0.0;
	double one = 1.0;
	long double wide_zero = 0.0L;
	float small = 0.5f;
	_Complex double empty = 0.0;
	_Complex double full = 1.0;

	int a = !one;
	int b = !zero;
	int c = !wide_zero;
	int d = !small;
	int e = !(long double)3;
	int f = !(float)(2 - 2);
	int g = !empty;
	int h = !full;

	if (a != 0 || b != 1 || c != 1 || d != 0 || e != 0 || f != 1 || g != 1 || h != 0) {
		return 1;
	}
	return 0;
}
