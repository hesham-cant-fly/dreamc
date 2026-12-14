// <float.h> (5.2.4.2.2): the characteristics of the floating point types.
#include <float.h>
int main(void) {
	if (FLT_RADIX != 2) return 1;
	if (FLT_MANT_DIG != 24 || DBL_MANT_DIG != 53) return 2;
	if (FLT_DIG != 6 || DBL_DIG != 15) return 3;
	if (FLT_MAX_10_EXP != 38 || DBL_MAX_10_EXP != 308) return 4;
	if (!(DBL_MAX > 1e308)) return 5;
	if (!(FLT_MAX > 3e38f)) return 6;
	if (!(DBL_EPSILON > 0.0 && DBL_EPSILON < 1e-15)) return 7;
	if (!(DBL_MIN < 1e-300 && DBL_MIN > 0.0)) return 8;
	if (DBL_DECIMAL_DIG != 17) return 9;
	if (sizeof(float) != 4 || sizeof(double) != 8) return 10;
	return 0;
}
