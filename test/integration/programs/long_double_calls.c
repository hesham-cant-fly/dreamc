// A long double argument travels in the area of the call and a long double result
// comes back on the x87 stack, so a call hands the value over unchanged, at full
// precision (3.2.3, 6.5.2.2).
#include <stdarg.h>

long double lhalf(long double x) { return x / 2.0L; }

long double lsum(long double a, long double b) { return a + b; }

long double lmix(int n, double d, long double x) {
	return (long double)n + d + x;
}

long double pick(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long double x = va_arg(ap, long double);
	va_end(ap);
	return x;
}

int main(void) {
	if (lhalf(3.0L) != 1.5L) return 1;
	if (lsum(1.5L, 2.5L) != 4.0L) return 2;
	if (lmix(1, 2.5, 3.0L) != 6.5L) return 3;
	// A value that only an 80 bit long double keeps survives the round trip.
	long double third = 1.0L / 3.0L;
	if (lhalf(third) * 2.0L != third) return 4;
	if (lsum(third, third) != third * 2.0L) return 5;
	if (pick(1, third) != third) return 6;
	return 0;
}
