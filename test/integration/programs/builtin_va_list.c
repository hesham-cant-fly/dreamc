// A system header names the compiler's own va_list type instead of spelling the
// struct out. musl's bits/alltypes.h writes these two lines, and both have to land
// on the type the backend reads (7.15.1.1, 3.5.7). The builtins are what a system
// <stdarg.h> expands va_start, va_arg and va_end to, so this file needs no header.
typedef __builtin_va_list va_list;
typedef __builtin_va_list __isoc_va_list;

static long mixed(int count, ...) {
	va_list ap;
	__isoc_va_list copy;
	long total = 0;
	__builtin_va_start(ap, count);
	copy[0] = ap[0];
	total += (long)__builtin_va_arg(ap, int);
	total += (long)(__builtin_va_arg(ap, double) * 2);
	__builtin_va_end(ap);
	// The copy was taken before anything was read, so it reads the same arguments.
	total += (long)__builtin_va_arg(copy, int);
	__builtin_va_end(copy);
	return total;
}

int main(void) {
	// Two unsigned ints and two pointers, which is the System V x86-64 va_list.
	if (sizeof(va_list) != 24) return 1;
	if (sizeof(__isoc_va_list) != sizeof(va_list)) return 2;
	if (mixed(2, 5, 2.5) != 5 + 5 + 5) return 3;
	return 0;
}
