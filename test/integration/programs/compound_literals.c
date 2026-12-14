// A compound literal is an object with no name, and its initializer is checked
// against the literal's type the way an object's is (6.5.2.5, 6.7.9). Without
// that the values inside it have no type, which the backend needs: a union
// compound literal with a brace list inside it used to take the compiler down.
union u { double d[2]; double z; };
struct t { int a[2]; int b; };
int main(void) {
	union u both = ((union u){{1.0, 2.0}});
	union u one = ((union u){{3.0}});
	union u named = ((union u){.d = {4.0, 5.0}});
	struct t s = ((struct t){{6, 7}, 8});
	if ((int)both.z != 1) return 1;
	if ((int)one.z != 3) return 2;
	if ((int)named.z != 4) return 3;
	if (s.a[0] != 6 || s.a[1] != 7 || s.b != 8) return 4;
	if (((struct t){{1, 2}, 3}).b != 3) return 5;
	if (((struct t){{1, 2}, 3}).a[1] != 2) return 6;
	return 0;
}
