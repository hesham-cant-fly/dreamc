/* Structs returned by value: two eightbytes in %rax and %rdx, a bigger one in
   an object the caller names (System V ABI 3.2.3). */
struct small { int a; int b; };
struct big { int a; int b; int c; int d; int e; };
struct small make_small(int a, int b) { struct small s; s.a = a; s.b = b; return s; }
struct big make_big(int base) { struct big b; b.a = base; b.b = base + 1; b.c = base + 2; b.d = base + 3; b.e = base + 4; return b; }
int sum_big(struct big b) { return b.a + b.b + b.c + b.d + b.e; }
int main(void) {
	struct small s = make_small(3, 4);
	struct big b = make_big(10);
	if (s.a != 3 || s.b != 4) return 1;
	if (b.a != 10 || b.e != 14) return 2;
	if (sum_big(make_big(1)) != 15) return 3;
	if (sum_big(b) != 60) return 4;
	s = make_small(7, 8);
	if (s.a != 7 || s.b != 8) return 5;
	b = make_big(20);
	if (b.a != 20 || b.e != 24) return 6;
	return 0;
}
