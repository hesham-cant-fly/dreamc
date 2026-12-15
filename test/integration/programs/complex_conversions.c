// A complex value whose two sides are of different kinds: the checker brings the
// sides of an operator to one type (6.3.1.8), the halves of a side are read as the
// kind that side holds, and a cast from one complex kind to another converts each
// half (6.3.1.5). "I" is a float complex, so "1.0 + 2.0 * I" mixes the kinds.
#include <complex.h>

double _Complex scale(double _Complex z, double k) {
	return z * k;
}

float _Complex addf(float _Complex a, float _Complex b) {
	return a + b;
}

int main(void) {
	double _Complex z = 1.0 + 2.0 * I;
	if (z != CMPLX(1.0, 2.0)) return 1;
	if (2.0 * I != CMPLX(0.0, 2.0)) return 2;
	float _Complex f = 1.0f + 2.0f * I;
	if (f != CMPLXF(1.0f, 2.0f)) return 3;
	// A double complex and a float complex in one expression: the float side is
	// read as the kind it holds and the result is a double complex.
	double _Complex sum = z + f;
	if (sum != CMPLX(2.0, 4.0)) return 4;
	double _Complex scaled = scale(z, 2.0);
	if (scaled != CMPLX(2.0, 4.0)) return 5;
	float _Complex added = addf(f, CMPLXF(0.5f, 0.5f));
	if (added != CMPLXF(1.5f, 2.5f)) return 6;
	// A cast from one complex kind to the other converts both halves.
	double _Complex widened = (double _Complex)f;
	if (widened != CMPLX(1.0, 2.0)) return 7;
	float _Complex narrowed = (float _Complex)z;
	if (narrowed != CMPLXF(1.0f, 2.0f)) return 8;
	// A compound assignment whose value is of the other kind.
	double _Complex total = z;
	total += f;
	if (total != CMPLX(2.0, 4.0)) return 9;
	return 0;
}
