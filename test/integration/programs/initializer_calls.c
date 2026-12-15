// A value in an initializer list may be a call, whose result the frame has to have
// room for before the function starts: the scan walks the items of the list, not
// only the list itself (6.7.8).
#include <complex.h>

struct pair { int tag; long double value; };
struct cz { int tag; double _Complex z; };
struct nested { long double a; struct pair p; float _Complex c; };

int bump(int x) { return x + 1; }
long double half(long double x) { return x / 2.0L; }

int main(void) {
	int n = bump(4);
	if (n != 5) return 1;
	struct pair p = {bump(2), half(5.0L)};
	if (p.tag != 3 || p.value != 2.5L) return 2;
	struct cz z = {bump(3), CMPLX(1.5, -2.5)};
	if (z.tag != 4) return 3;
	if (z.z != CMPLX(1.5, -2.5)) return 4;
	struct nested d = {half(2.5L), {bump(4), half(13.0L)}, CMPLXF(1.5f, -0.5f)};
	if (d.a != 1.25L) return 5;
	if (d.p.tag != 5 || d.p.value != 6.5L) return 6;
	if (d.c != CMPLXF(1.5f, -0.5f)) return 7;
	int arr[3] = {bump(0), bump(1), bump(2)};
	if (arr[0] != 1 || arr[1] != 2 || arr[2] != 3) return 8;
	struct pair list[2] = {{bump(1), half(3.0L)}, {.value = half(7.0L), .tag = bump(8)}};
	if (list[0].tag != 2 || list[0].value != 1.5L) return 9;
	if (list[1].tag != 9 || list[1].value != 3.5L) return 10;
	return 0;
}
