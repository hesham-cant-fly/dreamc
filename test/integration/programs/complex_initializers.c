// A real value initializing a complex object gives the real part and leaves the
// imaginary part zero, both in an object the compiler fills in and in one built
// while the program runs (6.7.8p11).
#include <complex.h>

struct cz { int tag; double _Complex z; };
struct small { float _Complex f; int tag; };
static struct cz sz = {2, 1.5};
static double _Complex top = 2.5;
static struct small ss = {.f = 0.5f, .tag = 7};

int main(void) {
	if (sz.tag != 2) return 1;
	if (sz.z != CMPLX(1.5, 0.0)) return 2;
	if (top != CMPLX(2.5, 0.0)) return 3;
	if (ss.f != CMPLXF(0.5f, 0.0f)) return 4;
	if (ss.tag != 7) return 5;
	struct cz local = {3, 4.5};
	if (local.z != CMPLX(4.5, 0.0)) return 6;
	if (local.tag != 3) return 7;
	struct small sl = {.f = 1.25f, .tag = 9};
	if (sl.f != CMPLXF(1.25f, 0.0f)) return 8;
	if (sl.tag != 9) return 9;
	return 0;
}
