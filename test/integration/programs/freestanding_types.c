// The types and macros of <stddef.h> and <stdint.h>, which a freestanding
// implementation still has to provide (C99 4p6).
#include <iso646.h>
#include <stddef.h>
#include <stdint.h>

struct pair {
	int first;
	int second;
};

int main(void) {
	int n = 0;
	if (sizeof(size_t) == 8 and sizeof(ptrdiff_t) == 8 and sizeof(wchar_t) == 4) {
		n += 1;
	}
	if (sizeof(int32_t) == 4 and sizeof(uint64_t) == 8 and sizeof(intptr_t) == 8) {
		n += 2;
	}
	if (INT32_MAX == 2147483647 and UINT64_MAX == 18446744073709551615UL and INT8_MIN == -128) {
		n += 4;
	}
	if (offsetof(struct pair, second) == 4 and SIZE_MAX == UINT64_MAX) {
		n += 8;
	}
	int *p = NULL;
	if (p == NULL and INT64_C(3) == 3L and UINT32_C(4) == 4U) {
		n += 16;
	}
	return n;
}
