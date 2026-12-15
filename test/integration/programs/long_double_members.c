// A long double member is an object of its own, so an initializer copies its bytes
// into the place in the object rather than writing a double there (6.7.8p13).
struct pair { int tag; long double value; };
struct deep { long double a; struct pair p; };
struct mixed { int tag; double d; long double value; };
static struct pair st = {1, 2.75L};
static struct deep sd = {1.25L, {5, 6.5L}};
struct pair bump(struct pair h) {
	h.value += 1.0L;
	h.tag += 1;
	return h;
}
int main(void) {
	struct pair a = {3, 4.5L};
	if (a.tag != 3 || a.value != 4.5L) return 1;
	if (st.tag != 1 || st.value != 2.75L) return 2;
	if (sd.a != 1.25L || sd.p.tag != 5 || sd.p.value != 6.5L) return 3;
	struct pair g = bump(a);
	if (g.tag != 4 || g.value != 5.5L) return 4;
	if (a.value != 4.5L) return 5;
	struct deep d = {0.5L, {7, 8.25L}};
	if (d.a != 0.5L || d.p.tag != 7 || d.p.value != 8.25L) return 6;
	struct mixed m = {9, 1.5, 2.25L};
	if (m.tag != 9 || m.d != 1.5 || m.value != 2.25L) return 7;
	return 0;
}
