// An argument that did not fit in the registers is read with va_arg from the area
// of the call, and a long double is sixteen byte aligned there: the pointer moves
// up to the next boundary, so an argument before it whose size is not a multiple
// of sixteen leaves a gap that is skipped (3.5.7).
#include <stdarg.h>

struct three_longs {
	long x;
	long y;
	long z;
};

static struct three_longs three(long x, long y, long z) {
	struct three_longs value;
	value.x = x;
	value.y = y;
	value.z = z;
	return value;
}

// Twenty four bytes of argument before the long double, so the value starts eight
// bytes past the end of them.
static long after_aggregate(int count, ...) {
	va_list ap;
	struct three_longs value;
	long double number;
	va_start(ap, count);
	value = va_arg(ap, struct three_longs);
	number = va_arg(ap, long double);
	va_end(ap);
	if (value.x != 1 || value.y != 2 || value.z != 3) return -1;
	return (long)number;
}

// A long double that starts the area, and one after an int, which leaves eight
// bytes of padding before it.
static long two_numbers(int count, ...) {
	va_list ap;
	long double first;
	int middle;
	long double second;
	va_start(ap, count);
	first = va_arg(ap, long double);
	middle = va_arg(ap, int);
	second = va_arg(ap, long double);
	va_end(ap);
	return (long)first * 100 + middle * 10 + (long)second;
}

int main(void) {
	if (after_aggregate(2, three(1, 2, 3), 4.5L) != 4) return 1;
	if (two_numbers(3, 2.5L, 7, 3.5L) != 273) return 2;
	return 0;
}
