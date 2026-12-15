// va_arg reads a complex value the way the call handed it over: its two halves are
// a struct of two reals to the ABI, so they come from the vector registers or the
// area of the call, and the value is a place of its own (7.15.1.1, 3.5.7).
#include <complex.h>
#include <stdarg.h>

struct pair { int a, b; };
struct big { long x, y; };

long double mixed(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long double total = 0;
	struct pair p = va_arg(ap, struct pair);
	total += p.a * 100 + p.b;
	long double d = va_arg(ap, long double);
	total += d;
	double _Complex z = va_arg(ap, double _Complex);
	if (z != CMPLX(5.0, 6.0)) total += 1000;
	float _Complex f = va_arg(ap, float _Complex);
	if (f != CMPLXF(1.5f, -0.5f)) total += 2000;
	struct big b = va_arg(ap, struct big);
	total += b.x + b.y;
	va_end(ap);
	return total;
}

int main(void) {
	struct pair p = {1, 2};
	struct big b = {30, 40};
	double _Complex z = CMPLX(5.0, 6.0);
	float _Complex f = CMPLXF(1.5f, -0.5f);
	long double got = mixed(1, p, 7.5L, z, f, b);
	if (got != 102 + 7.5L + 70) return 1;
	return 0;
}
