typedef unsigned long size_t;
_Alignas(8) _Alignas(64) int global_two;
struct holder { char tag; _Alignas(8) _Alignas(32) int value; };
int main(void) {
	_Alignas(64) _Alignas(16) int strict;
	_Alignas(8) _Alignas(128) int widest;
	struct holder h;
	strict = 1;
	widest = 2;
	if ((size_t)&strict % 64 != 0) return 1;
	if ((size_t)&widest % 128 != 0) return 2;
	if ((size_t)&global_two % 64 != 0) return 3;
	if ((size_t)&h.value % 32 != 0) return 4;
	if (strict != 1 || widest != 2) return 5;
	return 0;
}
