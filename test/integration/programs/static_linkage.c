// Objects with static storage duration: one that starts with its own address,
// one whose address is cast to another pointer type, one whose declaration comes
// before its definition, one declared in a block under a name of its own, and a
// thread-local one. The value each one starts with has to be the one the C rules
// give it (6.2.2, 6.2.4, 6.6p9).

static void *self = &self;
int total = 5;
static int *casted = (int *)&total;
static void *as_void = &total;
extern int declared_first;
static _Thread_local int thread_value = 4;

int declared_first;

int block_self(void) {
	static void *here = &here;
	return here == (void *)&here;
}

int counter(void) {
	static int calls;
	calls += 1;
	return calls;
}

int main(void) {
	if (self != (void *)&self) return 1;
	if (!block_self()) return 2;
	if (declared_first != 0) return 3;
	declared_first = 9;
	if (declared_first != 9) return 4;
	if (thread_value != 4) return 5;
	thread_value = 5;
	if (thread_value != 5) return 6;
	if (counter() != 1) return 7;
	if (counter() != 2) return 8;
	if (*casted != 5) return 9;
	if (*(int *)as_void != 5) return 10;
	total = 6;
	if (*casted != 6) return 11;
	return 0;
}
