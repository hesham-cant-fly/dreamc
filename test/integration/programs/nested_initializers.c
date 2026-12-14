/* Nested initializers and designators: a struct inside a struct, an array of
   arrays, a designator naming a member inside another member, and an index
   designator (6.7.8). */
struct inner { int a; int b; };
struct outer { struct inner in; int c; };
int main(void) {
	struct outer o = { {1, 2}, 3 };
	if (o.in.a != 1 || o.in.b != 2 || o.c != 3) return 1;
	int m[2][3] = { {1, 2, 3}, {4, 5, 6} };
	if (m[1][2] != 6) return 2;
	struct outer d = { .c = 9, .in.b = 8 };
	if (d.c != 9 || d.in.b != 8) return 3;
	int a[4] = { [2] = 7, [0] = 5 };
	if (a[0] != 5 || a[2] != 7) return 4;
	return 0;
}
