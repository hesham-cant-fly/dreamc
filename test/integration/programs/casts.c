/* Casts between floating point and integer types, and between integer types
   (6.3.1.4, 6.3.1.5). */
int main(void) {
	double d = 3.75;
	if ((int)d != 3) return 1;
	double negative = -3.75;
	if ((int)negative != -3) return 2;
	int j = 7;
	if ((double)j != 7.0) return 3;
	if ((float)j != 7.0f) return 4;
	unsigned u = 3000000000u;
	if ((double)u < 2999999999.0) return 5;
	if ((char)300 != 44) return 6;
	if ((long long)1e18 != 1000000000000000000LL) return 7;
	return 0;
}
