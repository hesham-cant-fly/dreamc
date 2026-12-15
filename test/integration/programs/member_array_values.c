// An array member stands for a pointer to its first element, so its value is the
// place it stands in, not the bytes read out of that place (6.3.2.1). A complex
// member is an object of its own in the same way.
#include <complex.h>

struct row { int cells[3]; int n; };
struct mixed { int tag; double _Complex z; long double wide; };

int sum_row(struct row r) {
	int total = 0;
	for (int *p = r.cells; p < r.cells + 3; p++) total += *p;
	return total;
}

int main(void) {
	struct row r = {{4, 5, 6}, 7};
	int *q = r.cells;
	if (*q != 4) return 1;
	if (q[1] != 5) return 2;
	if (r.cells + 1 != &r.cells[1]) return 3;
	if (*(r.cells + 2) != 6) return 4;
	if (r.n != 7) return 5;
	if (sum_row(r) != 15) return 6;
	struct row list[2] = {{{1, 2, 3}, 0}, {{7, 8, 9}, 1}};
	if (sum_row(list[1]) != 24) return 7;
	if (list[0].cells[2] != 3) return 8;
	struct mixed m = {9, CMPLX(1.5, -2.5), 3.25L};
	if (m.z != CMPLX(1.5, -2.5)) return 9;
	double _Complex *zp = &m.z;
	if (*zp != CMPLX(1.5, -2.5)) return 10;
	long double *wp = &m.wide;
	if (*wp != 3.25L) return 11;
	if (m.tag != 9) return 12;
	return 0;
}
