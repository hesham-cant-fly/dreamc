/* An unnamed bit-field with a width of zero ends the unit it is in, so the next
   bit-field starts at the next boundary (6.7.2.1p11). It was laid out as an
   ordinary field, which packed the next one into the same byte. */
struct chars {
	unsigned char a : 3;
	unsigned char : 0;
	unsigned char b : 3;
};

struct ints {
	int a : 3;
	int : 2;
	int b : 3;
};

struct four {
	unsigned a : 7;
	unsigned b : 7;
	unsigned c : 7;
	unsigned d : 7;
};

int main(void) {
	struct chars c;
	struct ints i;
	struct four f;

	c.a = 7;
	c.b = 5;
	if (c.a != 7 || c.b != 5 || sizeof(struct chars) != 2) {
		return 1;
	}
	i.a = -1;
	i.b = 3;
	if (i.a != -1 || i.b != 3 || sizeof(struct ints) != 4) {
		return 2;
	}
	f.a = 100;
	f.b = 2;
	f.c = 3;
	f.d = 127;
	if (f.a != 100 || f.b != 2 || f.c != 3 || f.d != 127 || sizeof(struct four) != 4) {
		return 3;
	}
	return 0;
}
