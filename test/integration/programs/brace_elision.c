struct S { int a[2]; int b; };
struct In { int x; int y; };
struct T { struct In in; int z; };

int main(void) {
	struct S s = {1, 2, 3};
	if (s.a[0] != 1) return 1;
	if (s.a[1] != 2) return 2;
	if (s.b != 3) return 3;
	struct T t = {4, 5, 6};
	if (t.in.x != 4) return 4;
	if (t.in.y != 5) return 5;
	if (t.z != 6) return 6;
	int m[2][2] = {{1}, {3, 4}};
	if (m[0][0] != 1) return 7;
	if (m[0][1] != 0) return 8;
	if (m[1][0] != 3) return 9;
	if (m[1][1] != 4) return 10;
	int flat[2][2] = {1, 2, 3, 4};
	if (flat[1][0] != 3) return 11;
	return 0;
}
