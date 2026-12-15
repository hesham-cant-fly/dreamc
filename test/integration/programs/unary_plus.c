/* Unary plus gives the promoted operand, so +c on a char is an int (6.5.3.3).
   A value narrower than int keeps its width unless the promotion is applied,
   which the LLVM backend notices as a mismatch and the x86 backend as a wrong
   result. */
int main(void) {
	unsigned char big = 200;
	signed char small = -1;
	short wide = -300;

	int a = +big;
	int b = +small;
	int c = +wide;
	unsigned long d = +big + 1u;
	int e = (+small) + 1;
	int f = sizeof(+big) == sizeof(int) && sizeof(+wide) == sizeof(int);

	/* A promoted operand takes part in a binary operator at its new width. */
	int g = (+small) * 5;
	long h = (+big) - 400;

	if (a != 200 || b != -1 || c != -300 || d != 201 || e != 0 || !f || g != -5 || h != -200) {
		return 1;
	}
	return 0;
}
