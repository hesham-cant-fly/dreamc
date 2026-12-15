// A compound assignment to a bit-field reads the field with its own bits and
// writes it back with them, so the fields that share its storage unit keep theirs
// (6.5.16, 6.7.2.1).
struct flags { unsigned lo : 3; unsigned mid : 5; signed hi : 4; };

struct flags add_one(struct flags f) {
	f.lo += 1;
	f.mid += 2;
	f.hi -= 1;
	return f;
}

int main(void) {
	struct flags f = {1, 2, 3};
	struct flags g = add_one(f);
	if (g.lo != 2) return 1;
	if (g.mid != 4) return 2;
	if (g.hi != 2) return 3;
	if (f.lo != 1 || f.mid != 2 || f.hi != 3) return 4;
	struct flags h = f;
	h.lo += 1;
	h.mid += 2;
	h.hi -= 1;
	if (h.lo != 2 || h.mid != 4 || h.hi != 2) return 5;
	struct flags k = {0, 0, 0};
	k.mid |= 0x1f;
	if (k.mid != 31 || k.lo != 0 || k.hi != 0) return 6;
	k.lo += 7;
	if (k.lo != 7) return 7;
	k.hi -= 1;
	if (k.hi != -1) return 8;
	if (k.mid != 31) return 9;
	struct flags *p = &k;
	p->mid -= 16;
	if (p->mid != 15 || p->lo != 7) return 10;
	return 0;
}
