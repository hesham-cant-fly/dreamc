int sum(int n) {
	int a[n];
	int i;
	for (i = 0; i < n; i++) {
		a[i] = i + 1;
	}
	int total = 0;
	for (i = 0; i < n; i++) {
		total += a[i];
	}
	return total;
}
int main(void) {
	int n = 4;
	int a[n];
	a[0] = 1;
	a[3] = 7;
	if (a[0] + a[3] != 8) return 1;
	if (sizeof a != n * 4) return 2;
	if (sum(5) != 15) return 3;
	if (sum(10) != 55) return 4;
	return 0;
}
