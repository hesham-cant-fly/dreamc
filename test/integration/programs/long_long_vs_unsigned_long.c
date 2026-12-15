/* The usual arithmetic conversions pick unsigned long long for a long long next
   to an unsigned long: the ranks differ but the widths are the same, so neither
   type holds the other and both sides become unsigned (6.3.1.8). */
int main(void) {
	unsigned long u = 12;
	long long s = -16;
	unsigned long long wide = -1;

	/* A negative long long next to an unsigned long is a huge unsigned value. */
	if (s <= u) {
		return 1;
	}
	if (u >= s) {
		return 2;
	}
	/* The same conversion decides a conditional expression's type. */
	if ((-7 ? u : (long long)5) > 0 && (-7 ? u : (long long)5) != 12ull) {
		return 3;
	}
	/* Where the signed type really is wider, it wins: int next to unsigned short. */
	{
		int small = -1;
		unsigned short us = 1;
		if (small >= us) {
			return 4;
		}
	}
	/* A long next to an unsigned long is an unsigned long, so -1 is huge. */
	{
		long negative = -1;
		if (!(negative >= u)) {
			return 5;
		}
	}
	if (wide + u != 11ull) {
		return 6;
	}
	return 0;
}
