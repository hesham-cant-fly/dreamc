// An aggregate read with va_arg comes out of the register save area or the area of
// the call, whichever the ABI put it in, and a second one is read where the first
// left off (7.15.1.1, 3.5.7).
#include <stdarg.h>

struct pair { int a, b; };
struct big { long a, b, c; };
struct odd { int tag; long value; };

long read_pairs(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long total = 0;
	for (int i = 0; i < n; i++) {
		struct pair p = va_arg(ap, struct pair);
		total += p.a * 10 + p.b;
	}
	va_end(ap);
	return total;
}

long read_bigs(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long total = 0;
	for (int i = 0; i < n; i++) {
		struct big b = va_arg(ap, struct big);
		total += b.a + b.b + b.c;
	}
	va_end(ap);
	return total;
}

long read_mixed(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long total = 0;
	for (int i = 0; i < n; i++) {
		struct odd o = va_arg(ap, struct odd);
		total += o.tag * 100 + o.value;
	}
	va_end(ap);
	return total;
}

int main(void) {
	struct pair p1 = {1, 2}, p2 = {3, 4};
	if (read_pairs(2, p1, p2) != 12 + 34) return 1;
	struct big b1 = {1, 2, 3}, b2 = {4, 5, 6}, b3 = {7, 8, 9};
	if (read_bigs(3, b1, b2, b3) != 6 + 15 + 24) return 2;
	struct odd o1 = {1, 11}, o2 = {2, 22};
	if (read_mixed(2, o1, o2) != 111 + 222) return 3;
	return 0;
}
