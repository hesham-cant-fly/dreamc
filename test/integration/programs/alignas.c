/* _Alignas: an object with a stricter alignment than its type asks for, at file
   scope, in a block, and as a member of a struct (6.7.5). The checks are on the
   addresses, which is what the alignment is for. */
typedef unsigned long size_t;

_Alignas(16) int g16;
_Alignas(32) char buf[3];
_Alignas(double) char d_aligned[4];
_Alignas(2) char two[1];
_Alignas(64) int g64;

struct line {
	char tag;
	_Alignas(16) int value;
	char tail;
};

union pair {
	char c;
	_Alignas(8) short s;
};

struct line object;

int main(void) {
	_Alignas(16) int local;
	static _Alignas(32) int kept;
	local = 1;
	kept = 2;
	if ((size_t)&local % 16 != 0) return 1;
	if ((size_t)&kept % 32 != 0) return 2;
	if ((size_t)&g16 % 16 != 0) return 3;
	if ((size_t)buf % 32 != 0) return 4;
	if ((size_t)d_aligned % 8 != 0) return 5;
	if ((size_t)two % 2 != 0) return 6;
	if ((size_t)&g64 % 64 != 0) return 7;
	/* A member that asks for 16 pushes the member after it past its own bytes, and
	   the record's own alignment up with it. */
	if ((size_t)&object.value % 16 != 0) return 8;
	if (_Alignof(struct line) != 16) return 9;
	if (sizeof(struct line) != 32) return 10;
	if (_Alignof(union pair) != 8) return 11;
	if ((size_t)&object % 16 != 0) return 12;
	object.tag = 4;
	object.value = 8;
	object.tail = 16;
	return local + kept + g16 + object.tag + object.value + object.tail - 31;
}
