// <stdarg.h> (7.16): a variadic function that reads each kind of argument.
#include <stdarg.h>
double total(int count, ...) {
	va_list ap;
	double sum = 0;
	int i;
	va_start(ap, count);
	for (i = 0; i < count; i++) {
		sum += va_arg(ap, double);
	}
	va_end(ap);
	return sum;
}
int count_ints(int count, ...) {
	va_list ap, copy;
	int sum = 0;
	int i;
	va_start(ap, count);
	va_copy(copy, ap);
	for (i = 0; i < count; i++) {
		sum += va_arg(ap, int);
	}
	va_end(ap);
	sum += va_arg(copy, int);
	va_end(copy);
	return sum;
}
int main(void) {
	if (total(3, 1.5, 2.5, 3.0) != 7.0) return 1;
	if (count_ints(2, 10, 20) != 40) return 2;
	return 0;
}
