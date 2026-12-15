// Aggregates passed to and handed back from a call that is not variadic: each
// eightbyte goes in the register of its class, an aggregate bigger than two
// eightbytes goes in the area on the stack, and one that is handed back comes in the
// register of each eightbyte's class, or through the pointer the caller passes when
// it is bigger than two eightbytes (3.2.3).
struct pair { int a, b; };
struct two_doubles { double x, y; };
struct mixed { int i; double d; };
struct three { long a, b, c; };

long take_three_double(struct three t, double x) {
	return t.a + t.b + t.c + (long)x;
}

double take_pair_mixed(struct pair p, struct mixed m, int n) {
	return p.a + p.b + m.i + m.d + n;
}

struct pair make_pair(int a, int b) {
	struct pair p = {a, b};
	return p;
}

struct three make_three(long a, long b, long c) {
	struct three t = {a, b, c};
	return t;
}

struct two_doubles make_doubles(double x, double y) {
	struct two_doubles d = {x, y};
	return d;
}

struct mixed make_mixed(int i, double d) {
	struct mixed m = {i, d};
	return m;
}

int main(void) {
	struct three th = {5, 6, 7};
	struct pair p = {1, 2};
	struct mixed m = {3, 4.5};
	if (take_three_double(th, 3.0) != 21) return 1;
	if (take_pair_mixed(p, m, 4) != 14.5) return 2;
	struct pair made = make_pair(3, 4);
	if (made.a != 3 || made.b != 4) return 3;
	struct three big = make_three(5, 6, 7);
	if (big.a != 5 || big.b != 6 || big.c != 7) return 4;
	struct two_doubles d = make_doubles(1.5, 2.5);
	if (d.x != 1.5 || d.y != 2.5) return 5;
	struct mixed mixed = make_mixed(9, 1.5);
	if (mixed.i != 9 || mixed.d != 1.5) return 6;
	return 0;
}
