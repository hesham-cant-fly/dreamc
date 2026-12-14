// Calls with arguments in registers and on the stack.
int add6(int a, int b, int c, int d, int e, int f) {
	return a + b + c + d + e + f;
}

int add8(int a, int b, int c, int d, int e, int f, int g, int h) {
	return a + b + c + d + e + f + g + h;
}

int main(void) {
	return add6(1, 2, 3, 4, 5, 6) + add8(1, 1, 1, 1, 1, 1, 1, 1);
}
