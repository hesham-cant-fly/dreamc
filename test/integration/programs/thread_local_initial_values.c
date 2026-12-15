// The block of thread-local objects is built at the entry point from the segment
// the linker describes, so an object's initial value is the one it was declared
// with, whatever the environment holds (6.7.4p4).
_Thread_local int counter = 5;
_Thread_local long wide = 1234567890123L;
_Thread_local char text[4] = "abc";
static _Thread_local int hidden = 41;
int main(void) {
	if (counter != 5) return 1;
	if (wide != 1234567890123L) return 2;
	if (text[0] != 'a' || text[2] != 'c' || text[3] != 0) return 3;
	if (hidden != 41) return 4;
	counter += 1;
	if (counter != 6) return 5;
	hidden += 1;
	if (hidden != 42) return 6;
	return 0;
}
