// An object with static storage duration keeps its value between calls, and an
// extern declaration in a block names the object declared at file scope
// (6.2.4p3, 6.2.2p4).
int shared = 3;

int counter(void) {
	static int n = 0;
	n += 1;
	return n;
}

int twice(void) {
	static int n = 0;
	n += 1;
	return n;
}

int read_shared(void) {
	extern int shared;
	return shared;
}

int main(void) {
	counter();
	counter();
	return counter() + twice() + read_shared();
}
