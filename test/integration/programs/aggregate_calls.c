// Aggregates passed to and handed back from a call that is not variadic: each
// eightbyte goes in the register of its class, an aggregate bigger than two
// eightbytes goes in the area on the stack, and one that is handed back comes in the
// register of each eightbyte's class, or through the pointer the caller passes when
// it is bigger than two eightbytes (3.2.3).
struct pair { int a, b; };
struct two_doubles { double x, y; };
struct mixed { int i; double d; };
struct three { long a, b, c; };
// An eightbyte that holds a float and a member that is not one travels in an
// integer register, since the ABI hands over its bits and not the value of one
// member (3.2.3).
struct packed { float f; int i; };
struct two_floats { float a, b; };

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

struct packed make_packed(float f, int i) {
	struct packed r = {f, i};
	return r;
}

struct two_floats make_two_floats(float a, float b) {
	struct two_floats r = {a, b};
	return r;
}

float take_floats(struct two_floats t, float scale) {
	return (t.a + t.b) * scale;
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
	struct packed pk = make_packed(4.5f, 6);
	if (pk.f != 4.5f || pk.i != 6) return 7;
	struct two_floats tf = make_two_floats(1.5f, 2.5f);
	if (tf.a != 1.5f || tf.b != 2.5f) return 8;
	if (take_floats(tf, 2.0f) != 8.0f) return 9;
	return 0;
}
