// A declarator may be written in parentheses, which is how a header declares its
// public functions: lua.h writes every one of them that way. The parentheses change
// which part of the declarator the parameter list belongs to (6.7.6.3).

typedef int (*binary) (int a, int b);

static int add(int a, int b) {
	return a + b;
}

binary (pick) (void) {
	return add;
}

int (twice) (int x) {
	return x * 2;
}

int main(void) {
	return twice(pick()(2, 3));
}
