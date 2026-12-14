// Conversions: a floating point value to an integer truncates toward zero, a float
// literal is a float and not a double, and a comparison between a signed and an
// unsigned operand of the same rank is made unsigned (6.3.1, 6.4.4.2).
int main(void) {
	double d = -3.7;
	int i = d;
	if (i != -3) return 1;
	if ((int)3.9 != 3) return 2;
	if ((int)-0.5 != 0) return 3;
	double one = 1.1;
	float f = one;
	if (f != 1.1f) return 4;
	// A float widened to a double is not the double the literal 1.1 is, and it is
	// the larger of the two.
	if (f < 1.1) return 5;
	unsigned int u = 1;
	int minus = -1;
	if (minus < u) return 6;
	unsigned int wrapped = (unsigned int)minus;
	if (wrapped != 4294967295u) return 7;
	if ((int)wrapped != -1) return 8;
	return 0;
}
