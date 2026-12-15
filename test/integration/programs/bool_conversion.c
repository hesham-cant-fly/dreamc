static _Bool static_half = 0.5;
static _Bool static_zero = 0.0;
static _Bool static_big = 1e300;

// Any scalar converted to _Bool compares with zero: a value between zero and one
// is true, where the integer it truncates to would be zero (6.3.1.2). A static
// object starting with such a value is the same rule worked out while compiling
// (6.6p6).
int main(void) {
	double half = 0.5;
	double zero = 0.0;
	double negzero = -0.0;
	double big = 1e300;
	float fhalf = 0.5f;
	_Bool a = half;
	_Bool b = zero;
	_Bool c = negzero;
	_Bool d = big;
	_Bool e = fhalf;
	if (a != 1) return 1;
	if (b != 0) return 2;
	if (c != 0) return 3;
	if (d != 1) return 4;
	if (e != 1) return 5;
	if ((_Bool)0.25 != 1) return 6;
	if ((_Bool)(double)0 != 0) return 7;
	long double ld = 0.5L;
	if ((_Bool)ld != 1) return 8;
	if (static_half != 1) return 9;
	if (static_zero != 0) return 10;
	if (static_big != 1) return 11;
	return 0;
}
