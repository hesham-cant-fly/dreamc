// <stdint.h> (7.20): the exact, least and fast integer types, their limits and
// the macros that build a constant of one.
#include <stdint.h>
int main(void) {
	int8_t small = -128;
	uint8_t byte = 255;
	int16_t half = -32768;
	uint16_t uhalf = 65535;
	int32_t word = INT32_MAX;
	uint32_t uword = UINT32_MAX;
	int64_t big = INT64_MIN;
	uint64_t ubig = UINT64_MAX;
	intptr_t as_int = (intptr_t)&small;
	uintmax_t widest = UINTMAX_MAX;
	if (sizeof(int8_t) != 1 || sizeof(uint8_t) != 1) return 1;
	if (sizeof(int16_t) != 2 || sizeof(int32_t) != 4) return 2;
	if (sizeof(int64_t) != 8 || sizeof(uint64_t) != 8) return 3;
	if (small != -128 || byte != 255) return 4;
	if (half != -32768 || uhalf != 65535) return 5;
	if (word != 2147483647 || uword != 4294967295U) return 6;
	if (big >= 0 || ubig < 1) return 7;
	if (as_int == 0) return 8;
	if (widest < 1) return 9;
	if (INT8_C(5) != 5 || UINT16_C(7) != 7) return 10;
	if (INT64_C(9) != 9 || UINT32_C(11) != 11) return 11;
	if (SIZE_MAX < 1 || PTRDIFF_MAX < 1) return 12;
	return 0;
}
