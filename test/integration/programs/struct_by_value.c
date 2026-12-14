/* Structs passed by value: two eightbytes in registers, more on the stack
   (System V ABI 3.2.3). */
struct small { int a; int b; };
struct big { int a; int b; int c; int d; int e; };
int sum_small(struct small s) { return s.a + s.b; }
int sum_big(struct big b) { return b.a + b.b + b.c + b.d + b.e; }
int mixed(int first, struct small s, int last) { return first + s.a + s.b + last; }
int main(void) {
	struct small s = {3, 4};
	struct big b = {1, 2, 3, 4, 5};
	if (sum_small(s) != 7) return 1;
	if (sum_big(b) != 15) return 2;
	if (mixed(10, s, 20) != 37) return 3;
	return 0;
}
