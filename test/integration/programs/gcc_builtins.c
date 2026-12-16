// The two GCC builtins that stand for something simpler, lowered by the checker:
// __builtin_expect is the value it is given, and __builtin_constant_p is a constant
// that says whether its argument is one (6.6). A header uses the second to choose
// between an initializer and a call, so it has to fold where an array bound or a
// static initializer asks for a constant expression.
static int counter;
static int bump(void) {
	counter += 1;
	return counter;
}

static const int folded = __builtin_constant_p(1 + 2);
static int table[__builtin_constant_p(2 * 3) ? 4 : 1];

int main(void) {
	int value = 7;
	if (__builtin_expect(value > 3, 1) != 1) return 1;
	if (__builtin_expect(value + 1, 0) != 8) return 2;
	// The argument is evaluated once, and its side effect happens once.
	if (__builtin_expect(bump(), 0) != 1) return 3;
	if (counter != 1) return 4;
	if (__builtin_constant_p(1 + 2) != 1) return 5;
	if (__builtin_constant_p("text") != 1) return 6;
	if (__builtin_constant_p(value) != 0) return 7;
	if (__builtin_constant_p(bump()) != 0) return 8;
	if (counter != 1) return 9;
	if (folded != 1) return 10;
	if (sizeof table != 4 * sizeof(int)) return 11;
	// A constant condition picks the branch at once, and the other one is not run.
	if ((__builtin_constant_p(3 * 3) ? 5 : bump()) != 5) return 12;
	if (counter != 1) return 13;
	return 0;
}
