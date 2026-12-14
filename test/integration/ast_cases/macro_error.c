// A token that came out of a macro: the error points at the expansion and the
// note points at the place the macro was used.
#define TWO 1 2
int main(void) {
	return TWO;
}
