// A call through a function pointer, written with and without the * of the
// pointer, and a pointer cast to an integer (6.5.3.2, 6.3.2.1).
int add(int a, int b) { return a + b; }

int main(void) {
	int (*p)(int, int) = add;
	int one = (*p)(1, 2);
	int two = p(3, 4);
	int a[2];
	unsigned long step = (unsigned long)(a + 1) - (unsigned long)a;
	return one + two + (int)step;
}
