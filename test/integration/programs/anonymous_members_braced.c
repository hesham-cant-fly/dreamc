struct s { int tag; struct { int a, b; }; };
int main(void) {
	struct s v = {1, {2, 3}};
	if (v.tag != 1) return 1;
	if (v.a != 2) return 2;
	if (v.b != 3) return 3;
	v.a = 5;
	if (v.a != 5) return 4;
	return 0;
}
