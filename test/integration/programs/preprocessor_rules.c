// Rules from 6.10: a macro name that appears inside its own expansion is not
// expanded again, # and ## build a string and a token, an empty argument is an
// empty string, and a comma inside parentheses is one argument (6.10.3.2, 6.10.3.3,
// 6.10.3.5).
#define f(x) (x + 1)
#define PASTE(a, b) a##b
#define STRING(x) #x
#define XSTRING(x) STRING(x)
#define TWO 2
#define CALL(a, b) ((a) + (b))
#define COUNT(...) sizeof((int[]){__VA_ARGS__}) / sizeof(int)

int main(void) {
	if (f(1) != 2) return 1;
	int PASTE(va, r) = 9;
	if (var != 9) return 2;
	if (STRING(TWO)[0] != 'T') return 3;
	if (XSTRING(TWO)[0] != '2') return 4;
	if (STRING()[0] != 0) return 5;
	if (CALL((1, 2), 3) != 5) return 6;
	if (CALL(1,
	         2) != 3) return 7;
	if (COUNT(1, 2, 3) != 3) return 8;
	if (COUNT(7) != 1) return 9;
	const char *s = STRING(a "b" c);
	if (s[0] != 'a' || s[1] != ' ') return 10;
#if UNDEFINED_THING == 0
#else
	return 11;
#endif
#if defined UNDEFINED_THING
	return 12;
#endif
	return 0;
}
