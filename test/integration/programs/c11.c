_Static_assert(sizeof(int) == 4, "int is four bytes");
_Thread_local int counter;
_Noreturn void stop_here(void);

// _Generic picks the association the checker chose, and that is the one
// generated.
int kind(int value) {
	return _Generic(value, int: 1, default: 2);
}

// A member with no name of its own gives its members to the struct that holds
// it (6.7.2.1).
struct point {
	int tag;
	struct {
		int x;
		int y;
	};
};

int main(void) {
	_Atomic int a = 1;
	_Alignas(16) int b = 2;
	counter = 3;
	if (kind(a) != 1) return 1;
	if (a + b + counter != 6) return 2;
	struct point p;
	p.x = 3;
	p.y = 4;
	if (sizeof p != 12) return 3;
	if (p.x + p.y != 7) return 4;
	if (&p.y != (int *)((char *)&p + 8)) return 5;
	return 0;
}
