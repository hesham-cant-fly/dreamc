/* #line renumbers the lines after it and may rename the file, and _Pragma is the
   operator form of #pragma; a pragma the compiler does not know is ignored
   (6.10.4, 6.10.6, 6.10.9). */
#pragma this pragma means nothing here
_Pragma("once")

#line 40 "renamed.c"

int main(void) {
	if (__LINE__ != 42) return 1;
	if (sizeof(__FILE__) != 10) return 2;
	return 0;
}
