/* An operation is made in its operand type, and its result has that type: in
   unsigned int, 1 - 4294967295u is 2, and the 64 bit register the x86 backend
   works in has to be cut back to 32 bits afterwards (6.5.5). */
int main(void) {
	unsigned int one = 1u;
	unsigned int minus_one = 4294967295u;
	unsigned int small = one - minus_one;
	int narrow = 2147483647;
	int over;
	unsigned char byte = 250;
	unsigned char wrap;

	if (small != 2u) {
		return 1;
	}
	over = narrow + 1;
	if (over != -2147483647 - 1) {
		return 2;
	}
	wrap = byte + 10;
	if (wrap != 4) {
		return 3;
	}
	if (one * minus_one != 4294967295u) {
		return 4;
	}
	return 0;
}
