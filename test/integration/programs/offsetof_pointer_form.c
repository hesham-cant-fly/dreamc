// offsetof as a header writes it when the compiler has no builtin for it: the
// address of a member of the null object, cast to an integer. gcc counts that as an
// integer constant expression, so an enum, a static initializer and a static
// assertion may all be built from it (6.6p6, 7.17).

typedef unsigned long size_t;

#define offsetof(type, member) ((size_t)&((type *)0)->member)

struct inner {
	char a;
	int b;
};

struct outer {
	char first;
	struct inner in;
	double d;
	int tail[4];
};

enum { INNER_B = offsetof(struct inner, b), OUTER_D = offsetof(struct outer, d) };

static int values[] = { offsetof(struct outer, first), INNER_B, OUTER_D, offsetof(struct outer, tail[2]) };

_Static_assert(offsetof(struct inner, b) == 4, "the int after a char starts at 4");
// Two addresses in the null object compare as constants too, the way gcc folds them.
_Static_assert(&((struct outer *)0)->d == (double *)16, "the double starts 16 bytes in");

int main(void) {
	int total = 0;
	total += (int)offsetof(struct outer, in.b);
	total += (int)offsetof(struct outer, d);
	total += (int)offsetof(struct outer, tail[3]);
	total += INNER_B + OUTER_D;
	total += values[0] + values[1] + values[2] + values[3];
	return total % 251;
}
