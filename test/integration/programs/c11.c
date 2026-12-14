_Static_assert(sizeof(int) == 4, "int is four bytes");
_Thread_local int counter;
_Noreturn void stop_here(void);

// _Generic picks the association the checker chose, and that is the one
// generated.
int kind(int value) {
	return _Generic(value, int: 1, default: 2);
}

int main(void) {
	_Atomic int a = 1;
	_Alignas(16) int b = 2;
	counter = 3;
	if (kind(a) != 1) return 1;
	if (a + b + counter != 6) return 2;
	return 0;
}
