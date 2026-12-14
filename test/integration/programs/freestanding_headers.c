// A freestanding implementation still has to provide <iso646.h>, <limits.h> and
// <stdbool.h> (C99 4p6), so a program may include them and get their values.
#include <iso646.h>
#include <limits.h>
#include <stdbool.h>

int main(void) {
	bool yes = true;
	bool no = false;
	int n = 0;
	if (yes and not no) {
		n += 1;
	}
	if (CHAR_BIT == 8 and INT_MAX == 2147483647 and SCHAR_MIN == -128) {
		n += 2;
	}
	if (UCHAR_MAX == 255 and ULONG_MAX == 18446744073709551615UL and LLONG_MIN < 0) {
		n += 4;
	}
	if ((1 xor 1) == 0 and (6 bitand 3) == 2 and (compl 0) == -1) {
		n += 8;
	}
	return n;
}
