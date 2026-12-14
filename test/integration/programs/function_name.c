/* __func__ inside a function definition: the name of the function as a static
   array of const char, which the checker declares and the backends hand back as a
   string in the module (6.4.2.2). */
typedef unsigned long size_t;

int length_of_name(void) {
	size_t n = 0;
	while (__func__[n] != 0) n++;
	return (int)n;
}

const char *name_of(void) {
	return __func__;
}

int main(void) {
	if (length_of_name() != 14) return 1;
	const char *p = name_of();
	if (p[0] != 'n' || p[5] != 'o') return 2;
	if (__func__[0] != 'm') return 3;
	if (sizeof(__func__) != 5) return 4;
	return 0;
}
