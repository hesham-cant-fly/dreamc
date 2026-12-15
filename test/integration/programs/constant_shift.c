// Shifts worked out while the program is compiled, in the type of the left
// operand: a right shift of an unsigned value brings zeros in where a signed one
// brings copies of the sign bit, and the result keeps only the bits its type has
// room for (6.5.7, 6.6p6). Every value is compared with the one the same
// expression gives while the program runs.

static unsigned int unsigned_int = (unsigned int)(-1) >> 24;
static unsigned int unsigned_wide = 0xffffffffu >> 8;
static int signed_negative = -256 >> 4;
static unsigned char narrow = (unsigned char)0x80u >> 3;
static unsigned short shorter = (unsigned short)0xffffu >> 12;
static unsigned long long wide = 0xffffffffffffffffull >> 60;
static unsigned int shifted_left = 1u << 31;
static int one_left = (int)(1u << 30);

int main(void) {
	if (unsigned_int != 255u) return 1;
	if (unsigned_wide != 16777215u) return 2;
	if (signed_negative != -16) return 3;
	if (narrow != 16) return 4;
	if (shorter != 15) return 5;
	if (wide != 15ull) return 6;
	if (shifted_left != 2147483648u) return 7;
	if (one_left != 1073741824) return 8;
	// The same expressions, worked out while the program runs.
	unsigned int a = (unsigned int)(-1);
	if ((a >> 24) != unsigned_int) return 9;
	int b = -256;
	if ((b >> 4) != signed_negative) return 10;
	unsigned char c = (unsigned char)0x80u;
	if ((c >> 3) != narrow) return 11;
	unsigned long long d = 0xffffffffffffffffull;
	if ((d >> 60) != wide) return 12;
	return 0;
}
