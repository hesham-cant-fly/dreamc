// __builtin_choose_expr picks one of two expressions while the file is compiled, and
// the one it does not pick is not even checked; __builtin_unreachable promises that a
// place in the program is never reached (7.1.4p1).

int main(void) {
	int total = 0;
	total += __builtin_choose_expr(1, 1, 100);
	total += __builtin_choose_expr(0, 100, 2);
	total += __builtin_choose_expr(sizeof(int) == 4, 4, 100);
	// The branch not chosen does not have to be a value of the same type.
	total += __builtin_choose_expr(1, 8, "a string");
	if (total != 15) {
		__builtin_trap();
	}
	if (total == 15) {
		return total;
	}
	__builtin_unreachable();
}
