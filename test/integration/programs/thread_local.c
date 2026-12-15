_Thread_local int counter;
_Thread_local int start = 7;
_Thread_local int values[4];

int add(int by) {
	values[0] += by;
	counter += by;
	return values[0] + counter;
}

// An extern declaration of a thread-local object inside a block names the object
// the file already has, and is not a second one (6.2.2p4, 6.7.1p4).
int read_through_extern(void) {
	extern _Thread_local int counter;
	return counter;
}

int main(void) {
	if (start != 7) return 6;
	start += 1;
	if (start != 8) return 7;
	if (add(1) != 2) return 1;
	if (add(2) != 6) return 2;
	if (values[0] != 3) return 3;
	if (counter != 3) return 4;
	if (read_through_extern() != 3) return 10;
	if (&values[0] == &counter) return 5;
	return 0;
}
