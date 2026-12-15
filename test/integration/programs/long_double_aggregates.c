// An aggregate that holds nothing but a long double is class X87: the ABI hands it
// over in memory and hands it back on the x87 stack, not in the registers a struct
// of that size would otherwise use (3.2.3).
struct one { long double v; };
struct two { long double a, b; };
struct tail { long double v; int tag; };
struct arr { long double v[1]; };
union uni { long double v; long double w; };
struct one f_one(struct one a) { return a; }
struct two f_two(struct two a) { return a; }
struct tail f_tail(struct tail a) { a.tag += 1; return a; }
struct arr f_arr(struct arr a) { return a; }
union uni f_uni(union uni a) { return a; }
long double sum(struct one a, struct two b, struct tail c, struct arr d, union uni e) {
	return a.v + b.a + b.b + c.v + c.tag + d.v[0] + e.v;
}
int main(void) {
	struct one a = {1.5L};
	if (f_one(a).v != 1.5L) return 1;
	struct two b = {2.5L, 3.5L};
	struct two rb = f_two(b);
	if (rb.a != 2.5L || rb.b != 3.5L) return 2;
	struct tail c = {4.5L, 7};
	struct tail rc = f_tail(c);
	if (rc.v != 4.5L || rc.tag != 8) return 3;
	if (c.tag != 7) return 4;
	struct arr d = {{6.5L}};
	if (f_arr(d).v[0] != 6.5L) return 5;
	union uni e = {7.5L};
	if (f_uni(e).v != 7.5L) return 6;
	long double total = sum(a, b, c, d, e);
	if (total != 1.5L + 2.5L + 3.5L + 4.5L + 7 + 6.5L + 7.5L) return 7;
	return 0;
}
