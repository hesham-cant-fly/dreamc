char message[] = "hi";
char fixed[4] = "abc";
char exact[3] = "abc";
char braced[4] = {"xyz"};

int main(void) {
	char local[5] = "hey";
	if (message[0] != 'h') return 1;
	if (message[2] != 0) return 2;
	if (sizeof message != 3) return 3;
	if (fixed[2] != 'c') return 4;
	if (fixed[3] != 0) return 5;
	if (exact[2] != 'c') return 6;
	if (local[0] != 'h') return 7;
	if (local[3] != 0) return 8;
	if (local[4] != 0) return 9;
	if (braced[0] != 'x') return 10;
	if (braced[3] != 0) return 11;
	return 0;
}
