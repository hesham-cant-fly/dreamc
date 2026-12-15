/* fildq reads a signed 64 bit integer, so an unsigned long long at or above 2^63
   is halved, loaded and doubled on the way to a long double, the same way it is
   for a double (6.3.1.4p2). */
int main(void) {
	unsigned long long top = 18446744073709551615ull;
	unsigned long long half = 9223372036854775808ull;
	long double a = (long double)top;
	long double b = (long double)half;
	long double c = (long double)(unsigned long)-1;
	long double small = (long double)7ull;
	long double negative = (long double)(long long)-5;

	if (a < 1.8e19L || a > 1.85e19L) {
		return 1;
	}
	if (b != 9223372036854775808.0L) {
		return 2;
	}
	if (c != a) {
		return 3;
	}
	if (small != 7 || negative != -5) {
		return 4;
	}
	return 0;
}
