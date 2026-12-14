/* An aggregate argument whose eightbytes hold floating point values goes in the SSE
   registers, and one that holds an integer eightbyte and an SSE one takes a register
   of each; a struct past two eightbytes is in the caller's area (3.5.7). The callee
   reads each eightbyte back from the register of its own class. */
struct floats { double x, y; };
struct one { double x; };
struct mixed { int a; double b; };
struct pair { int a, b; };
struct big { double x, y, z; };

double sum_floats(struct floats f) { return f.x + f.y; }
double sum_one(struct one o) { return o.x * 2; }
double sum_mixed(struct mixed m) { return m.a + m.b; }
int sum_pair(struct pair p) { return p.a + p.b; }
double sum_big(struct big b) { return b.x + b.y + b.z; }

double many(double a, struct floats f, double b, struct one o, struct mixed m) {
	return a + f.x + f.y + b + o.x + m.a + m.b;
}

int main(void) {
	struct floats f = {1.5, 2.5};
	struct one o = {4.0};
	struct mixed m = {3, 0.5};
	struct pair p = {7, 8};
	struct big b = {1, 2, 3};
	if (sum_floats(f) != 4.0) return 1;
	if (sum_one(o) != 8.0) return 2;
	if (sum_mixed(m) != 3.5) return 3;
	if (sum_pair(p) != 15) return 4;
	if (sum_big(b) != 6.0) return 5;
	if (many(1.0, f, 2.0, o, m) != 1.0 + 4.0 + 2.0 + 4.0 + 3.5) return 6;
	return 0;
}
