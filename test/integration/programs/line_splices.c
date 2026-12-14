/* A backslash before the line break is deleted before the source is cut into
   tokens (5.1.1.2), so it may stand inside a number, a punctuator, a string
   literal, a character constant or a name, and not only between tokens. */
int counter;

int main(void) {
	/* Inside a number, decimal, hexadecimal and floating. */
	if (12\
34 != 1234) return 1;
	if (0x1\
0 != 16) return 2;
	if (1.5\
e2 != 150.0) return 3;

	/* Inside a punctuator. */
	int i = 1;
	i +\
+;
	if (i != 2) return 4;
	int a = 1, b = 2;
	if (!(a <\
= b)) return 5;

	/* Inside a string literal, and inside a character constant, where the
	   backslash itself goes with the break. */
	if (sizeof("ab\
cd") != 5) return 6;
	if ('\
n' != 'n') return 7;

	/* Inside a name, and in a macro definition. */
	cou\
nter = 8;
	if (counter != 8) return 8;
	return 0;
}
