// Reading an aggregate out of a va_list: each eightbyte comes from the register of
// its class while those registers are left, and from the caller's area after that
// (3.5.7). The pair of ints takes one integer register and the two doubles take two
// vector ones, and the save area keeps a vector register sixteen bytes from the
// next, so the read copies them a byte eight at a time.
#include <stdarg.h>

struct pair { int a; int b; };
struct floats { double x, y; };

int sum_pairs(int count, ...) {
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

int first_x(int count, ...) {
	va_list ap;
	va_start(ap, count);
	struct floats f = va_arg(ap, struct floats);
	va_end(ap);
	return (int)(f.x * 100);
}

int second_y(int count, ...) {
	va_list ap;
	va_start(ap, count);
	struct floats f = va_arg(ap, struct floats);
	va_end(ap);
	return (int)(f.y * 100);
}

int main(void) {
	struct pair one = {1, 2};
	struct pair two = {3, 4};
	struct floats f = {1.0, 2.0};
	if (sum_pairs(2, one, two) != 10) return 1;
	if (first_x(1, f) != 100) return 2;
	if (second_y(1, f) != 200) return 3;
	return 0;
}
