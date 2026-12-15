// A bit-field is filled by the bits it owns in a storage unit the fields around
// it share, so an initializer writes those bits rather than the whole unit, both
// for an object the compiler fills in and for one built while the program runs
// (6.7.2.1, 6.7.8).
struct flags { unsigned a : 3; unsigned b : 5; signed c : 4; };
union small { struct flags f; unsigned raw; };
static struct flags one = {1, 2, -1};
static struct flags many[2] = {{7, 31, -8}, {.b = 9, .c = 3}};
static struct { int tag; struct flags f; } nested = {5, {2, 3, -4}};
static union small un = {.f = {3, 4, -2}};
int main(void) {
	if (one.a != 1 || one.b != 2 || one.c != -1) return 1;
	if (many[0].a != 7 || many[0].b != 31 || many[0].c != -8) return 2;
	if (many[1].a != 0 || many[1].b != 9 || many[1].c != 3) return 3;
	if (nested.tag != 5 || nested.f.a != 2 || nested.f.b != 3 || nested.f.c != -4) return 4;
	if (un.f.a != 3 || un.f.b != 4 || un.f.c != -2) return 5;
	struct flags auto_array[2] = {{1, 2, -1}, {.c = -5}};
	if (auto_array[0].a != 1 || auto_array[0].c != -1) return 6;
	if (auto_array[1].a != 0 || auto_array[1].c != -5) return 7;
	union small w = {.f = {1, 2, -1}};
	if (w.f.a != 1 || w.f.b != 2 || w.f.c != -1) return 8;
	return 0;
}
