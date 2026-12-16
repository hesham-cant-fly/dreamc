// __builtin_strlen counts the characters before the null that ends a string, which is
// what strlen gives back, and it counts them where the program runs (7.24.6.3).

int main(void) {
	char buffer[8];
	buffer[0] = 'a';
	buffer[1] = 'b';
	buffer[2] = 'c';
	buffer[3] = 0;
	char *p = buffer;
	int total = 0;
	total += __builtin_strlen(p) == 3 ? 1 : 0;
	total += __builtin_strlen("") == 0 ? 2 : 0;
	total += __builtin_strlen("0123456789") == 10 ? 4 : 0;
	// A string built while the program runs, so the count is not a constant.
	for (int i = 0; i < 5; i += 1) {
		buffer[i] = 'x';
	}
	buffer[5] = 0;
	total += __builtin_strlen(buffer) == 5 ? 8 : 0;
	return total;
}
