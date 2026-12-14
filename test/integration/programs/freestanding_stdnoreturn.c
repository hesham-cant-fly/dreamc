// <stdnoreturn.h> (7.23): noreturn on a function that does not come back.
#include <stdnoreturn.h>
noreturn void stop(int code);
int main(void) {
	if (__noreturn_is_defined != 1) return 1;
	return 0;
}
