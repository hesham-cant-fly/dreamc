// <stddef.h> (7.19): the types and macros a program needs to name what the
// compiler already knows.
#include <stddef.h>
struct pair { char a; int b; };
// offsetof is a constant expression, so an enum, a static object and a static
// assertion may all be built from it (7.17).
enum { PAIR_B = offsetof(struct pair, b) };
static const int pair_gap = offsetof(struct pair, b) - offsetof(struct pair, a);
_Static_assert(offsetof(struct pair, b) == 4, "the int after a char starts at 4");
int main(void) {
	size_t size = sizeof(struct pair);
	ptrdiff_t gap = offsetof(struct pair, b) - offsetof(struct pair, a);
	wchar_t wide = 65;
	max_align_t aligned;
	char *nothing = NULL;
	if (size != sizeof(struct pair)) return 1;
	if (gap != 4) return 2;
	if (wide != 65) return 3;
	if (nothing != 0) return 4;
	if ((size_t)-1 < 1) return 5;
	if (((size_t)(&aligned) % 16) != 0) return 6;
	if (sizeof(max_align_t) < 16) return 7;
	if (PAIR_B != 4 || pair_gap != 4) return 8;
	return 0;
}
