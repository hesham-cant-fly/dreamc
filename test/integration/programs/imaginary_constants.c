/* A floating constant written with an i suffix is imaginary: its real part is
   zero and its imaginary part is the number it spells (C99 6.4.4.2p4). The
   suffix that gives the precision comes first, so 1.5i is a double complex
   value and 1.5fi a float one. This compiler has no imaginary types, which
   6.2.5p13 leaves optional, so the constant has the complex type of its
   precision, the way gcc gives it under -std=c99. */
#include <complex.h>

double _Complex global_z = 2.5i;
float _Complex global_f = 1.5fi;

int main(void) {
	/* A static initializer fills the imaginary part and leaves the real one zero. */
	if (global_z != CMPLX(0.0, 2.5)) return 1;
	if (global_f != CMPLXF(0.0f, 1.5f)) return 2;

	/* An automatic one, of each precision. */
	double _Complex z = 2.5i;
	if (z != CMPLX(0.0, 2.5)) return 3;
	float _Complex f = 1.5fi;
	if (f != CMPLXF(0.0f, 1.5f)) return 4;
	long double _Complex l = 3.5li;
	if (l != CMPLXL(0.0L, 3.5L)) return 5;

	/* A constant used where a value is needed, without a name. */
	if ((2.5i) != CMPLX(0.0, 2.5)) return 6;
	if (2.5i * 2.0 != CMPLX(0.0, 5.0)) return 7;
	if (1.0 + 2.5i != CMPLX(1.0, 2.5)) return 8;

	/* Two sides of different widths are compared in the wider one. */
	long double _Complex wide = CMPLXL(0.0L, 3.5L);
	if (wide != 3.5i) return 9;
	if (3.5i != wide) return 10;
	if (2.5i != CMPLX(0.0, 2.5)) return 11;

	/* The sign is the sign of the whole value. */
	if (-2.5i != CMPLX(0.0, -2.5)) return 12;

	/* A real object takes the real part, which is zero. */
	double real = 2.5i;
	if (real != 0.0) return 13;
	return 0;
}
