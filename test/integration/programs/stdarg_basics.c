// <stdarg.h> and the three builtins behind it: a variadic function reads its
// arguments with va_start, va_arg and va_end, whether they arrived in registers
// or on the stack, as integers, doubles or long doubles, and va_copy copies the
// place a va_list has reached.
#include <stdarg.h>

int sum(int count, ...) {
	va_list ap;
	va_start(ap, count);
	int total = 0;
	for (int i = 0; i < count; i++) {
		total += va_arg(ap, int);
	}
	va_end(ap);
	return total;
}

int many(int a, int b, int c, int d, int e, int f, ...) {
	va_list ap;
	va_start(ap, f);
	int total = 0;
	for (int i = 0; i < 3; i++) {
		total += va_arg(ap, int);
	}
	va_end(ap);
	return total + a + b + c + d + e + f;
}

double dsum(int count, ...) {
	va_list ap;
	va_start(ap, count);
	double total = 0;
	for (int i = 0; i < count; i++) {
		total += va_arg(ap, double);
	}
	va_end(ap);
	return total;
}

long double lone(int n, ...) {
	va_list ap;
	va_start(ap, n);
	long double v = va_arg(ap, long double);
	va_end(ap);
	return v;
}

int twice(int n, ...) {
	va_list ap;
	va_list copy;
	va_start(ap, n);
	va_copy(copy, ap);
	int first = va_arg(ap, int);
	int again = va_arg(copy, int);
	va_end(copy);
	va_end(ap);
	return first * 10 + again;
}

int main(void) {
	int n = 0;
	if (sum(4, 1, 2, 3, 4) == 10) {
		n += 1;
	}
	if (many(1, 2, 3, 4, 5, 6, 10, 20, 30) == 81) {
		n += 2;
	}
	if ((int)dsum(3, 1.5, 2.5, 3.5) == 7) {
		n += 4;
	}
	if ((int)lone(1, (long double)3.0) == 3) {
		n += 8;
	}
	if (twice(2, 7, 8) == 77) {
		n += 16;
	}
	return n;
}
