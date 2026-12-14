// <iso646.h> (7.9): the spellings of the operators for a character set that has
// no symbols for them.
#include <iso646.h>
int main(void) {
	int a = 1, b = 2, bits = 3;
	if (not (a and b)) return 1;
	if ((a or b) != 1) return 2;
	if (a not_eq 1) return 3;
	if ((bits bitand 1) != 1) return 4;
	if ((bits bitor 4) != 7) return 5;
	if ((bits xor 3) != 0) return 6;
	if (compl 0 != -1) return 7;
	/* 1 & 2 is 0, then 0 | 4 is 4 and 4 ^ 1 is 5. */
	a and_eq b;
	if (a != 0) return 8;
	a or_eq 4;
	if (a != 4) return 9;
	a xor_eq 1;
	if (a != 5) return 10;
	return 0;
}
