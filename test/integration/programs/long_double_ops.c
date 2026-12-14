/* long double: a type of its own with a 16 byte layout, held and computed in 80
   bits, so it carries more precision than a double (6.2.5, 6.3.1.5). */
long double half(long double x) { return x / 2.0L; }

int main(void) {
	long double x = 1.5L;
	long double y = 2.5L;
	if (x + y != 4.0L) return 1;
	if (half(3.0L) != 1.5L) return 2;
	if ((x < y) != 1) return 3;
	if ((int)y != 2) return 4;
	if (sizeof(long double) != 16) return 5;
	// A third of one has more bits than a double can hold, so a long double that
	// went through a double and back is not the same number any more.
	long double third = 1.0L / 3.0L;
	double narrowed = (double)third;
	if (third == (long double)narrowed) return 6;
	return 0;
}
