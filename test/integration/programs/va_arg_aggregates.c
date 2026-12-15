// Reading an aggregate out of a va_list and handing one over: each eightbyte comes
// from the register of its own class while that class has a register left, and from
// the area on the stack after that, and an aggregate of more than two eightbytes is
// always in that area (3.5.7). The classes are counted apart, so a struct that has to
// go on the stack does not stop a later struct of the vector class from using the
// vector registers, which is what gcc does.
#include <stdarg.h>

struct pair { int a, b; };
struct two_doubles { double x, y; };
struct mixed { int i; double d; };
struct three { long a, b, c; };
struct floats { double x, y; };

int sum_pair(int count, ...) {
	va_list ap;
	int total = 0;
	va_start(ap, count);
	for (int i = 0; i < count; i++) {
		struct pair p = va_arg(ap, struct pair);
		total += p.a + p.b;
	}
	va_end(ap);
	return total;
}

double sum_doubles(int count, ...) {
	va_list ap;
	double total = 0;
	va_start(ap, count);
	for (int i = 0; i < count; i++) {
		struct two_doubles t = va_arg(ap, struct two_doubles);
		total += t.x + t.y;
	}
	va_end(ap);
	return total;
}

double sum_mixed(int count, ...) {
	va_list ap;
	double total = 0;
	va_start(ap, count);
	for (int i = 0; i < count; i++) {
		struct mixed m = va_arg(ap, struct mixed);
		total += m.i + m.d;
	}
	va_end(ap);
	return total;
}

long sum_three(int count, ...) {
	va_list ap;
	long total = 0;
	va_start(ap, count);
	for (int i = 0; i < count; i++) {
		struct three t = va_arg(ap, struct three);
		total += t.a + t.b + t.c;
	}
	va_end(ap);
	return total;
}

// The pair does not fit in the integer registers, so it goes on the stack, while the
// struct of two doubles still takes two vector registers.
double spilled_then_vector(int a, int b, int c, int d, int e, int f, ...) {
	va_list ap;
	va_start(ap, f);
	struct pair p = va_arg(ap, struct pair);
	struct floats q = va_arg(ap, struct floats);
	va_end(ap);
	return p.a + p.b + q.x + q.y;
}

int main(void) {
	struct pair p = {1, 2};
	struct two_doubles t = {1.5, 2.5};
	struct mixed m = {3, 4.5};
	struct three th = {5, 6, 7};
	struct floats f = {1.0, 2.0};
	if (sum_pair(2, p, p) != 6) return 1;
	if (sum_doubles(1, t) != 4.0) return 2;
	if (sum_mixed(2, m, m) != 15.0) return 3;
	if (sum_three(1, th) != 18) return 4;
	if (spilled_then_vector(1, 2, 3, 4, 5, 6, p, f) != 6.0) return 5;
	return 0;
}
