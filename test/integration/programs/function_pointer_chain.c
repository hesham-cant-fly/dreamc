// A pointer to a pointer to a function. The * of a pointer to a function names the
// function itself, so calling it is a call of what the pointer holds; the * of a
// pointer to a pointer is a pointer like any other, and what it holds is what is
// called (6.5.3.2).
static long add_two(long a, long b) { return a + b; }
static long times_two(long a, long b) { return a * b; }

struct holder {
	long (*call)(long, long);
};

int main(void) {
	long (*one)(long, long) = add_two;
	long (**two)(long, long) = &one;
	long (***three)(long, long) = &two;
	long (**picked)(long, long) = &one;
	if ((*picked)(1, 2) != 3) return 1;
	if ((**two)(3, 4) != 7) return 2;
	if ((**three)(5, 6) != 11) return 3;
	if ((***three)(5, 6) != 11) return 4;
	// The chain is a way to the pointer, not a copy of it, so changing what the
	// first pointer holds changes what every link calls.
	one = times_two;
	if ((*picked)(3, 4) != 12) return 5;
	if ((**two)(3, 4) != 12) return 6;
	struct holder hold = { times_two };
	struct holder *at = &hold;
	if (at->call(2, 3) != 6) return 7;
	if ((*at->call)(4, 5) != 20) return 8;
	return 0;
}
