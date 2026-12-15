// A value whose type is the type of the place it fills fills the whole place, with
// no braces around it: a call that hands back a struct is such a value, and so is a
// compound literal of an aggregate type (6.7.8p13).
struct pair { int a, b; };
struct line { struct pair from, to; };
struct pair make(int a, int b) { struct pair p = {a, b}; return p; }
int main(void) {
	struct pair one = make(1, 2);
	if (one.a != 1 || one.b != 2) return 1;
	struct pair list[2] = {make(3, 4), make(5, 6)};
	if (list[0].a != 3 || list[0].b != 4) return 2;
	if (list[1].a != 5 || list[1].b != 6) return 3;
	struct line l = {make(7, 8), make(9, 10)};
	if (l.from.a != 7 || l.to.b != 10) return 4;
	struct line m = {(struct pair){11, 12}, (struct pair){13, 14}};
	if (m.from.a != 11 || m.from.b != 12) return 5;
	if (m.to.a != 13 || m.to.b != 14) return 6;
	// A scalar filling an aggregate still goes to the first leaf, so the two rules
	// do not collide (6.7.8p20).
	struct pair flat[2] = {1, 2, 3, 4};
	if (flat[0].a != 1 || flat[0].b != 2 || flat[1].a != 3 || flat[1].b != 4) return 7;
	return 0;
}
