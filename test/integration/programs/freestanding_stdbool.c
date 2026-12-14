// <stdbool.h> (7.18): bool, true, false and the guard macro.
#include <stdbool.h>
int main(void) {
	bool yes = true;
	bool no = false;
	if (sizeof(bool) != 1) return 1;
	if (yes != 1 || no != 0) return 2;
	if (__bool_true_false_are_defined != 1) return 3;
	yes = 42;
	if (yes != 1) return 4;
	return 0;
}
