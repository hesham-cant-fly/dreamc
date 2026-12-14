struct Node {
	int value;
	struct Node *next;
};

int add(int a, int b);

int add(int a, int b) {
	return a + b;
}

static int unused(void) {
	return 0;
}

int variadic(const char *format, ...);

void takes_array(int values[], int count) {
	for (int i = 0; i < count; i++) {
		values[i] = 0;
	}
}

int initializers(void) {
	int a[3] = {1, 2, 3};
	int b[3] = {[2] = 1};
	struct Node n = {.value = 1, .next = 0};
	struct Node m = {1, 0};
	int local = {7};
	return a[0] + b[2] + n.value + m.value + local;
}

int recursion(int n) {
	if (n <= 1) {
		return 1;
	}
	return n * recursion(n - 1);
}
