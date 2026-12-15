/* Assigning one aggregate to another copies the whole object: a struct of one or
   two eightbytes, one of three or four, one too big for registers, a nested one,
   one with an array member, one whose only member is a long double (class X87),
   a union, and one with a bit-field (6.5.16.1, 3.2.3). Each copy is read back
   through the members it should have carried, and the value of the assignment is
   the object that was stored. */
struct small {
	int a;
	int b;
};

struct mixed {
	int a;
	double d;
};

struct big {
	long a, b, c, d, e;
};

struct nested {
	struct small s;
	struct big b;
};

struct witharray {
	int n;
	int cells[4];
};

struct x87 {
	long double v;
};

union shared {
	int i;
	double d;
	unsigned char bytes[8];
};

struct bits {
	unsigned a : 3;
	unsigned b : 5;
	int c;
};

static int take_small(struct small v) { return v.a * 10 + v.b; }
static long take_big(struct big v) { return v.a + v.b + v.c + v.d + v.e; }
static struct big give_big(void) {
	struct big made = {1, 2, 3, 4, 5};
	return made;
}

int main(void) {
	struct small s1 = {3, 4};
	struct small s2 = {0, 0};
	s2 = s1;
	if (s2.a != 3 || s2.b != 4) return 1;
	if (take_small(s2) != 34) return 2;

	struct mixed m1 = {7, 2.5};
	struct mixed m2 = {0, 0.0};
	m2 = m1;
	if (m2.a != 7 || m2.d != 2.5) return 3;

	struct big b1 = {1, 2, 3, 4, 5};
	struct big b2 = {0, 0, 0, 0, 0};
	b2 = b1;
	if (take_big(b2) != 15) return 4;
	struct big b3 = {0, 0, 0, 0, 0};
	if (take_big(b3 = b1) != 15) return 5;
	if (take_big(give_big()) != 15) return 6;

	struct nested n1 = {{1, 2}, {3, 4, 5, 6, 7}};
	struct nested n2 = {{0, 0}, {0, 0, 0, 0, 0}};
	n2 = n1;
	if (n2.s.a != 1 || n2.s.b != 2) return 7;
	if (take_big(n2.b) != 25) return 8;

	struct witharray w1 = {4, {10, 20, 30, 40}};
	struct witharray w2 = {0, {0, 0, 0, 0}};
	w2 = w1;
	if (w2.n != 4 || w2.cells[3] != 40) return 9;
	if (w1.cells[0] + w2.cells[0] != 20) return 10;

	struct x87 x1 = {3.5L};
	struct x87 x2 = {0.0L};
	x2 = x1;
	if (x2.v != 3.5L) return 11;

	union shared u1;
	u1.d = 2.5;
	union shared u2;
	u2.i = 0;
	u2 = u1;
	if (u2.d != 2.5) return 12;

	struct bits f1 = {5, 17, -3};
	struct bits f2 = {0, 0, 0};
	f2 = f1;
	if (f2.a != 5 || f2.b != 17 || f2.c != -3) return 13;

	/* An assignment's value is the object, so it can be handed to a call or have one
	   of its members read (6.5.16p3). */
	struct small s3 = {9, 8};
	struct small s4 = {0, 0};
	if (take_small(s4 = s3) != 98) return 14;
	if (s4.a != 9) return 15;
	if ((s4 = s3).b != 8) return 16;
	if (s4.b != 8) return 17;

	/* A conditional between two of them stands for one of them (6.5.15p4). */
	struct big b4 = {0, 0, 0, 0, 0};
	struct big b5 = {1, 1, 1, 1, 1};
	if (take_big(1 ? b2 : b5) != 15) return 18;
	if (take_big(0 ? b2 : b5) != 5) return 19;
	if ((0 ? b2 : b5).c != 1) return 20;
	return 0;
}
