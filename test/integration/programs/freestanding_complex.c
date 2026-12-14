// <complex.h> (7.3): complex, imaginary, I and the CMPLX macros that build a
// complex value from two real ones.
#include <complex.h>
int main(void) {
	_Complex double z = CMPLX(1.0, 2.0);
	_Complex double w = CMPLX(1.0, 2.0);
	_Complex float f = CMPLXF(3.0f, 4.0f);
	if (sizeof(complex double) != 16) return 1;
	if (sizeof(complex float) != 8) return 2;
	if (!(z == w)) return 3;
	if (z == CMPLX(1.0, 3.0)) return 4;
	if ((int)z != 1) return 5;
	if ((int)f != 3) return 4;
	if (!(I * I == -1.0)) return 6;
	return 0;
}
