_Static_assert(sizeof(int) == 4, "int is four bytes");
_Thread_local int counter;
_Noreturn void stop_here(void);

int main(void) {
	_Atomic int a = 1;
	_Alignas(16) int b = 2;
	counter = 3;
	if (a + b + counter != 6) return 2;
	return 0;
}
