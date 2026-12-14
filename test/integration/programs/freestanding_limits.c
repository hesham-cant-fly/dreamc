// <limits.h> (5.2.4.2.1): the ranges of the integer types.
#include <limits.h>
int main(void) {
	if (CHAR_BIT != 8) return 1;
	if (SCHAR_MAX != 127 || SCHAR_MIN != -128) return 2;
	if (UCHAR_MAX != 255) return 3;
	if (SHRT_MAX != 32767 || SHRT_MIN != -32768) return 4;
	if (USHRT_MAX != 65535) return 5;
	if (INT_MAX != 2147483647 || INT_MIN != -2147483647 - 1) return 6;
	if (UINT_MAX != 4294967295U) return 7;
	if (LONG_MAX != 9223372036854775807L) return 8;
	if (CHAR_MIN != -128) return 9;
	if (MB_LEN_MAX < 1) return 10;
	return 0;
}
