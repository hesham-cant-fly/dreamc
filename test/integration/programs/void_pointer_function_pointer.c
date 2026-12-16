// A pointer to void converts to and from a pointer to a function, not only one to
// an object: a function that hands back a callback says it has none by returning
// NULL, which is what lua's lua_atpanic does (6.3.2.3p1, which spells out object
// pointers only, so this follows gcc).

typedef int (*callback)(int);

static int twice(int value) { return value * 2; }
static int thrice(int value) { return value * 3; }

// The shape a header writes: the result type is spelled again in parentheses
// around the name.
static callback (pick) (int which) {
	void *nothing = (void *)0;
	if (which == 2) return thrice;
	if (which == 1) return twice;
	return nothing;
}

int main(void) {
	callback none = (void *)0;
	if (pick(1)(21) != 42) return 1;
	if (pick(2)(14) != 42) return 2;
	if (pick(0) != 0) return 3;
	if (none != 0) return 4;
	return 0;
}
