/* The predefined macros of 6.10.8 (ISO/IEC 9899:1999). */
#if __STDC__ != 1
#error __STDC__ must be 1
#endif

#if __STDC_VERSION__ < 199901L
#error __STDC_VERSION__ must be at least 199901L
#endif

#if __STDC_HOSTED__ != 0
#error this compiler is freestanding
#endif

#define HERE __LINE__

int main(void) {
	int line = __LINE__;
	if (line <= 0) return 1;
	if (HERE != line + 2) return 2;
	if (sizeof(__FILE__) < 2) return 3;
	if (sizeof(__DATE__) != 12) return 4;
	if (sizeof(__TIME__) != 9) return 5;
	return 0;
}
