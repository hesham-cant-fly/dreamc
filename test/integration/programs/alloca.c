// __builtin_alloca makes room on the stack for an object whose size is only known
// while the program runs, and the room lasts until the function returns (7.22.3).

int sum(int n) {
	int *room = __builtin_alloca(n * sizeof(int));
	for (int i = 0; i < n; i += 1) {
		room[i] = i;
	}
	int total = 0;
	for (int i = 0; i < n; i += 1) {
		total += room[i];
	}
	return total;
}

int main(void) {
	int total = 0;
	total += sum(4);
	total += sum(10);
	// Two allocations are two objects, each its own room.
	char *first = __builtin_alloca(16);
	char *second = __builtin_alloca(16);
	first[0] = 'a';
	second[0] = 'b';
	total += (first[0] == 'a' && second[0] == 'b') ? 1 : 100;
	// Room made inside a loop, and a block larger than the frame.
	for (int i = 0; i < 100; i += 1) {
		char *block = __builtin_alloca(1024);
		block[1023] = 1;
		total += block[1023];
	}
	return total % 251;
}
