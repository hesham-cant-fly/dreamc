// A designator chain reaches into a nested aggregate: an element of an element,
// and a member of a member (6.7.8).
struct In {
	int x;
	int y;
};

struct S {
	int a;
	struct In in;
};

int main(void) {
	int local[2][2] = {[1][0] = 7};
	struct S s = {.in.y = 9, .a = 2};
	if (local[0][0] != 0) return 1;
	if (local[1][0] != 7) return 5;
	if (s.a != 2) return 6;
	if (s.in.y != 9) return 7;
	return 0;
}
