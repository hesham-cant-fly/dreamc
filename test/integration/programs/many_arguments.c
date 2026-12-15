/* The System V ABI passes the first eight floating point arguments in the vector
   registers and the rest on the stack, and the callee has to read the ninth from
   there rather than from an integer register (3.5.7). */
static double nine(double a, double b, double c, double d, double e, double f, double g, double h, double i) {
	return a + b + c + d + e + f + g + h + i;
}

static double mixed(int a, int b, int c, int d, int e, int f, int g, int h,
                    double i, double j, double k, double l, double m,
                    double n, double o, double p, double q) {
	return (double)(a + b + c + d + e + f + g + h) + i + j + k + l + m + n + o + p + q;
}

static long ten(int a, int b, int c, int d, int e, int f, int g, int h, int i, int j) {
	return a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6 + g * 7 + h * 8 + i * 9 + j * 10;
}

int main(void) {
	if (nine(1, 2, 3, 4, 5, 6, 7, 8, 9) != 45.0) {
		return 1;
	}
	if (mixed(1, 2, 3, 4, 5, 6, 7, 8, 1, 2, 3, 4, 5, 6, 7, 8, 9) != 81.0) {
		return 2;
	}
	if (ten(1, 2, 3, 4, 5, 6, 7, 8, 9, 10) != 385) {
		return 3;
	}
	return 0;
}
