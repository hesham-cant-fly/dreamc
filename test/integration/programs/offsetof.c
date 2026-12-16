// __builtin_offsetof is the distance in bytes from the start of a type to one of
// its members. It is an integer constant expression, so an enum, a static array and
// a static assertion may all be built from one (7.17).

#define offsetof(type, member) __builtin_offsetof(type, member)

struct inner {
	char a;
	int b;
};

struct outer {
	char first;
	struct inner in;
	double d;
	int tail[4];
	union {
		int x;
		double y;
	} u;
};

enum {
	INNER_B = offsetof(struct inner, b),
	OUTER_D = offsetof(struct outer, d),
	OUTER_TAIL_2 = offsetof(struct outer, tail[2]),
};

static int offsets[] = { OUTER_D, OUTER_TAIL_2, offsetof(struct outer, u.y) };

_Static_assert(offsetof(struct inner, b) == 4, "the int after a char is 4 bytes in");

int main(void) {
	int total = 0;
	total += (int)offsetof(struct outer, first);
	total += (int)offsetof(struct outer, in.b);
	total += (int)offsetof(struct outer, d);
	total += (int)offsetof(struct outer, tail[2]);
	total += (int)offsetof(struct outer, u.y);
	total += INNER_B + OUTER_D + OUTER_TAIL_2;
	total += offsets[0] + offsets[1] + offsets[2];
	return total % 251;
}
