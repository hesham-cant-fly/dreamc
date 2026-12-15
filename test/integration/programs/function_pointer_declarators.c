// A declarator's parameter list is the one nearest its name, and a call through
// the function pointer it returns evaluates that pointer before it places the
// arguments (6.7.6.3, 6.5.2.2).
int twice(int x) { return 2 * x; }

int add_one(int x) { return x + 1; }

int (*pick(int i))(int) { return i ? twice : add_one; }

int (*pick_nested(int (*f)(int)))(int) { return f; }

int main(void) {
	if (pick(1)(4) != 8) return 1;
	if (pick(0)(4) != 5) return 2;
	if (pick_nested(add_one)(9) != 10) return 3;
	int (*table[2])(int) = {twice, add_one};
	if (table[1](41) != 42) return 4;
	return 0;
}
