/* Function pointers: a pointer to a function, &f, and a call through one
   (6.5.3.2, 6.3.2.3). */
int add(int a, int b) { return a + b; }
int mul(int a, int b) { return a * b; }
int apply(int (*op)(int, int), int a, int b) { return op(a, b); }
int main(void) {
	int (*fp)(int, int) = add;
	if (fp(2, 3) != 5) return 1;
	fp = &mul;
	if (fp(2, 3) != 6) return 2;
	if (apply(add, 4, 5) != 9) return 3;
	if (apply(fp, 4, 5) != 20) return 4;
	return 0;
}
