// __builtin_types_compatible_p answers whether two types are the same type while the
// file is compiled, and the answer is a constant (7.1.4p1).

int main(void) {
	int total = 0;
	total += __builtin_types_compatible_p(int, int) ? 1 : 0;
	total += __builtin_types_compatible_p(int, unsigned int) ? 100 : 0;
	total += __builtin_types_compatible_p(const int, int) ? 2 : 0;
	total += __builtin_types_compatible_p(int *, int *) ? 4 : 0;
	total += __builtin_types_compatible_p(char, signed char) ? 100 : 0;
	// The answer is a constant, so it can size an array.
	char check[__builtin_types_compatible_p(long, long) ? 1 : -1];
	check[0] = 0;
	return total + check[0];
}
