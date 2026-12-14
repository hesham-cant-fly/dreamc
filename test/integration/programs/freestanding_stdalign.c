// <stdalign.h> (7.15): alignas and alignof for a program that does not want to
// write _Alignas and _Alignof.
#include <stdalign.h>
#include <stddef.h>
int main(void) {
	alignas(16) char buffer[16];
	if (__alignas_is_defined != 1) return 1;
	if (alignof(char) != 1) return 2;
	if (alignof(int) != 4) return 3;
	if (alignof(double) != 8) return 4;
	if (((size_t)(buffer) % 16) != 0) return 5;
	return 0;
}
