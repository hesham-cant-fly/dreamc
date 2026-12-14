// Integer arithmetic and the operators that go with it.
int main(void) {
	int a = 7;
	int b = 3;
	int c = a * b - a / b + a % b;
	c += 2;
	c <<= 1;
	c |= 1;
	if (c == 41) {
		return 0;
	}
	return c;
}
