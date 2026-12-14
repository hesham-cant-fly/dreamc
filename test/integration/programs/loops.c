// for, while and do-while, with break and continue.
int main(void) {
	int sum = 0;
	for (int i = 0; i < 10; i++) {
		if (i == 7) {
			break;
		}
		if (i % 2 == 0) {
			continue;
		}
		sum += i;
	}
	int n = 0;
	while (n < 3) {
		n++;
	}
	do {
		n++;
	} while (n < 5);
	return sum + n;
}
