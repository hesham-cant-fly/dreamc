// Pointers, arrays and passing an array to a function.
int sum(int *values, int count) {
	int total = 0;
	for (int i = 0; i < count; i++) {
		total += values[i];
	}
	return total;
}

int main(void) {
	int values[5];
	for (int i = 0; i < 5; i++) {
		values[i] = i + 1;
	}
	int *p = values;
	int first = *p;
	int third = *(p + 2);
	return sum(values, 5) + first + third;
}
