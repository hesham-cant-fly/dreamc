/* cvtsi2sd reads a signed 64 bit integer, so an unsigned long long at or above
   2^63 is halved, converted and doubled back (6.3.1.4p2). */
int main(void) {
	unsigned long long big = 18446744073709551612ull;
	double d = big;
	unsigned long long half = 9223372036854775808ull;
	double h = half;
	if (d < 1.8e19 || d > 1.9e19) return 1;
	if (h != 9223372036854775808.0) return 2;
	if ((double)(unsigned long)-4 < 1.8e19) return 3;
	if ((double)18446744073709551615ull != 18446744073709551616.0) return 4;
	if ((double)1ull != 1.0) return 5;
	return 0;
}
