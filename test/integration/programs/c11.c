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
	union {
		int as_int;
		unsigned as_bits;
	};
};

int main(void) {
	_Atomic int a = 1;
	_Alignas(16) int b = 2;
	counter = 3;
	if (kind(a) != 1) return 1;
	if (a + b + counter != 6) return 2;
	if (__STDC_VERSION__ != 201112L) return 8;
	// The fences of <stdatomic.h>, which there is no header to declare here.
	__atomic_thread_fence(memory_order_seq_cst);
	__atomic_signal_fence(memory_order_acquire);
	if (memory_order_relaxed != 0) return 9;
	if (memory_order_seq_cst != 5) return 10;
	struct point p;
	p.x = 3;
	p.y = 4;
	if (sizeof p != 16) return 3;
	if (p.x + p.y != 7) return 4;
	if (&p.y != (int *)((char *)&p + 8)) return 5;
	p.as_int = 7;
	if (p.as_bits != 7u) return 6;
	if (&p.as_bits != (int *)((char *)&p + 12)) return 7;
	return 0;
}
