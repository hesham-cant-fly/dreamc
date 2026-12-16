// __builtin_memcpy, __builtin_memmove and __builtin_memset are the copies a header
// asks the compiler for instead of declaring the library function, and each gives
// back the address of the object it wrote (7.24.1).

int main(void) {
	char a[8];
	char b[8];
	__builtin_memset(a, 'x', 8);
	__builtin_memcpy(b, a, 8);
	b[0] = 'y';
	int total = 0;
	total += a[0] == 'x' && b[0] == 'y' ? 1 : 0;
	total += a[7] == 'x' && b[7] == 'x' ? 2 : 0;
	// A move that overlaps upwards, which a forward copy gets wrong.
	char s[] = "abcdefgh";
	__builtin_memmove(s + 2, s, 6);
	total += s[0] == 'a' && s[2] == 'a' && s[7] == 'f' ? 4 : 0;
	// And one that overlaps downwards.
	char t[] = "abcdefgh";
	__builtin_memmove(t, t + 2, 6);
	total += t[0] == 'c' && t[5] == 'h' ? 8 : 0;
	char *p = __builtin_memcpy(b, "hi", 3);
	total += p == b && b[0] == 'h' && b[2] == 0 ? 16 : 0;
	total += __builtin_memset(b, 0, 3) == b ? 32 : 0;
	return total;
}
