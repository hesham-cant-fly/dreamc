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
	// The size of the object is what sizeof reports, not the room the stack gave
	// it: a VLA of five ints is twenty bytes even though the stack is lowered by
	// a whole sixteen byte step (6.5.3.4).
	{
		int m = 5;
		int b[m];
		int c[3];
		b[0] = 1;
		b[4] = 2;
		if (sizeof b != 20) return 5;
		if (sizeof c != 12) return 6;
		if (b[0] + b[4] != 3) return 7;
	}
	return 0;
}
