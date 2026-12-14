// A freestanding implementation has to provide <stdalign.h> and <stdnoreturn.h>
// (C11 4p6), so a program may include them and get the two macros each one has.
#include <stdalign.h>
#include <stdnoreturn.h>

noreturn void stop(void);

_Alignas(16) int aligned;

int main(void) {
	int local;
	if (alignof(int) != 4) return 1;
	if (alignof(struct { char c; int i; }) != 4) return 2;
	alignas(16) char buffer[4];
	if ((unsigned long)buffer % 16 != 0) return 3;
	if ((unsigned long)&aligned % 16 != 0) return 4;
	local = 1;
	return local - 1;
}
