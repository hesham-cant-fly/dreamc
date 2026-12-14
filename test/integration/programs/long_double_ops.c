/* long double: a type of its own with a 16 byte layout, computed with the same
   double precision instructions, so its low eight bytes are what is used (6.2.5,
   6.3.1.5). */
long double half(long double x) { return x / 2.0L; }

int main(void) {
	long double x = 1.5L;
	long double y = 2.5L;
	if (x + y != 4.0L) return 1;
	if (half(3.0L) != 1.5L) return 2;
	if ((x < y) != 1) return 3;
	if ((int)y != 2) return 4;
	if (sizeof(long double) != 16) return 5;
	return 0;
}
