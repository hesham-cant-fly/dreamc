/* Both sides of a comparison are converted to their common type (6.3.1.8), so
   -2 and 4294967294u are the same value: an int next to an unsigned int is
   compared as an unsigned int. The x86 backend compared 64 bit registers, where
   the sign extended int looked far smaller. */
int main(void) {
	unsigned int big = 4294967294u;
	int minus_two = -2;
	unsigned int divisor = 2u;
	int minus_one = -1;

	if (!(big >= minus_two) || !(big == minus_two) || big < minus_two) {
		return 1;
	}
	if (!(minus_two >= big)) {
		return 2;
	}
	/* The same conversion decides a division: -1 / 2u is 2147483647. */
	if (minus_one / divisor != 2147483647u) {
		return 3;
	}
	if (minus_one % divisor != 1u) {
		return 4;
	}
	/* A signed comparison of the same values is still signed. */
	if (!(minus_two < 1)) {
		return 5;
	}
	return 0;
}
