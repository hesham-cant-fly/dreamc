// The macros of <float.h>, which a freestanding implementation still has to
// provide (C99 4p6). The numbers are the target's: binary32, binary64 and the
// x87 80 bit long double.
#include <float.h>
#include <iso646.h>

int main(void) {
	int n = 0;
	if (FLT_RADIX == 2 and FLT_MANT_DIG == 24 and DBL_MANT_DIG == 53 and LDBL_MANT_DIG == 64) {
		n += 1;
	}
	if (FLT_DIG == 6 and DBL_DIG == 15 and LDBL_DIG == 18) {
		n += 2;
	}
	if (FLT_MAX_EXP == 128 and DBL_MAX_EXP == 1024 and LDBL_MAX_EXP == 16384) {
		n += 4;
	}
	if (FLT_MIN_EXP == -125 and DBL_MIN_EXP == -1021 and LDBL_MIN_EXP == -16381) {
		n += 8;
	}
	if (FLT_MAX > 3.4e38F and DBL_MAX > 1.7e308 and LDBL_MAX_EXP == 16384) {
		n += 16;
	}
	if (FLT_EPSILON < 1.2e-7F and FLT_EPSILON > 1.1e-7F and DBL_EPSILON < 2.3e-16) {
		n += 32;
	}
	if (FLT_MIN > 1.1e-38F and FLT_MIN < 1.2e-38F and DBL_MIN > 2.2e-308) {
		n += 64;
	}
	return n;
}
