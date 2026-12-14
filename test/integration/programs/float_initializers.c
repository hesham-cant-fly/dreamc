// A floating point initial value: a member of a struct, and an object with static
// storage duration, which .data takes as the bits the object holds.
struct S {
	int a;
	float f;
	double d;
};

struct S g = {2, 3.5f, 4.5};
double top = 2.5;
float small = 1.5f;

int main(void) {
	struct S s = {1, 1.5f, 2.5};
	if (s.a != 1) return 1;
	if (s.f != 1.5f) return 2;
	if (s.d != 2.5) return 3;
	if (g.a != 2) return 4;
	if (g.f != 3.5f) return 5;
	if (g.d != 4.5) return 6;
	if (top != 2.5) return 7;
	if (small != 1.5f) return 8;
	return 0;
}
