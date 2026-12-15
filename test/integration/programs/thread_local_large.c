// The block of thread-local objects is asked of the kernel at the entry point, as
// large as the segment the linker describes, so a program with more thread-local
// bytes than a page still starts (6.7.4p4).
_Thread_local char big[9000] = {1, 2, 3};
_Thread_local long tail = 7;
int main(void) {
	if (big[0] != 1 || big[1] != 2 || big[2] != 3) return 1;
	if (big[8999] != 0) return 2;
	if (tail != 7) return 3;
	big[8999] = 4;
	tail += 1;
	if (big[8999] != 4 || tail != 8) return 4;
	return 0;
}
