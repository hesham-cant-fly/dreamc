int arithmetic(int a, int b) {
	int c = a + b * 2 - a / b % 3;
	c = -a + +b;
	c = a << 2 | b >> 1 & ~a ^ b;
	c = !a && b || a == b;
	c = a < b ? a : b;
	c += 1;
	c -= 1;
	c *= 2;
	c /= 2;
	c %= 3;
	c <<= 1;
	c >>= 1;
	c &= 7;
	c |= 8;
	c ^= 15;
	return c;
}

struct Node {
	int value;
	struct Node *next;
};

int postfix(int *p, struct Node *n) {
	int a = p[1] + *p;
	a = n->value + (*n).value;
	p[0] += 1;
	p++;
	++p;
	return a;
}

int calls(int (*f)(int), int x) {
	return f(x) + (int)sizeof(int) + (int)sizeof x + (int)_Alignof(double);
}

int casts(void) {
	double d = 1.5;
	int i = (int)d;
	long l = (long)(i + 1);
	return i + (int)l;
}

int literals(void) {
	int a = 42, b = 0x2a, c = 052, d = 42u, e = 42l, f = 42ll;
	double g = 1.5, h = 1e9, i = 0x1p3;
	float j = 1.5f;
	long double k = 1.5l;
	char l = 'a';
	char *m = "text" " joined";
	return a + b + c + d + e + f + (int)g + (int)h + (int)i + (int)j + (int)k + l + m[0];
}
