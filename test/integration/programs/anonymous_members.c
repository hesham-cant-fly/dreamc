/* Anonymous members: reached by plain name, filled by designator, with a bit-field
   inside one and a struct inside an anonymous union (6.7.2.1p13). */
struct bits { unsigned lo : 4; unsigned hi : 4; };
struct outer {
	int tag;
	struct { int a, b; };
	union { long w; struct { short lo, hi; }; };
	struct { struct bits f; int extra; };
};
static struct outer g = {.tag = 1, .a = 2, .b = 3, .w = 0x00020001, .f = {5, 6}, .extra = 7};
int main(void) {
	struct outer v = {.tag = 10, .a = 20, .b = 30, .w = 0x00040003, .f = {1, 2}, .extra = 40};
	if (v.tag != 10) return 1;
	if (v.a != 20 || v.b != 30) return 2;
	if (v.lo != 3 || v.hi != 4) return 3;
	if (v.f.lo != 1 || v.f.hi != 2) return 4;
	if (v.extra != 40) return 5;
	if (g.tag != 1 || g.a != 2 || g.b != 3) return 6;
	if (g.lo != 1 || g.hi != 2) return 7;
	if (g.f.lo != 5 || g.f.hi != 6 || g.extra != 7) return 8;
	v.a = 99;
	if (v.a != 99 || v.b != 30) return 9;
	v.f.hi += 1;
	if (v.f.hi != 3 || v.f.lo != 1) return 10;
	struct outer copy = v;
	copy.b = 1;
	if (v.b != 30 || copy.b != 1) return 11;
	struct outer pos = {10, 20, 30};
	if (pos.tag != 10 || pos.a != 20 || pos.b != 30) return 12;
	return 0;
}
