/* A long double argument that follows another argument in the caller's area is
   sixteen byte aligned, and an argument after it starts on eight (3.5.7). The
   first function reads them as parameters, the second through va_arg, and the
   third is called while an operand of an addition is still pushed, which is
   where the stack has to be left aligned for the frame of the callee. */
#include <stdarg.h>

struct pair { int a; int b; };

/* Six integers fill the registers, so the long double, the pair and the second
   long double all sit in the area the caller lays out. */
long double mixed(int a, int b, int c, int d, int e, int f, long double x, struct pair p, long double y) {
	return x + y + p.a + p.b + a + b + c + d + e + f;
}

/* The same kind of argument, read by the function itself. */
long double summed(int n, ...) {
	va_list ap;
	long double first;
	long double second;
	long double third;
	va_start(ap, n);
	first = va_arg(ap, long double);
	second = va_arg(ap, long double);
	third = va_arg(ap, long double);
	va_end(ap);
	if (n != 3) return 0;
	return first + second + third;
}

long double with_operand(int n, ...) {
	va_list ap;
	long double value;
	va_start(ap, n);
	value = va_arg(ap, long double);
	va_end(ap);
	return value;
}

int main(void) {
	struct pair p;
	p.a = 3;
	p.b = 4;
	if (mixed(1, 2, 3, 4, 5, 6, 0.5L, p, 0.25L) != 28.75L) return 1;
	if (summed(3, 1.5L, 2.5L, 3.5L) != 7.5L) return 2;
	if (1.0L + with_operand(1, 2.5L) != 3.5L) return 3;
	return 0;
}
