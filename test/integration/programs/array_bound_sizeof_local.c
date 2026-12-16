// An array bound worked out with sizeof of an object declared in the same block is
// an integer constant expression, so the array is a fixed one and not a variable
// length array (6.6p6, 6.7.6.2p2). Code generation asks for the bound again, with
// no scope left to find the object in, so the answer has to come from what type
// checking already worked out.

static int bound_from_locals(void) {
	unsigned long wide = 1;
	unsigned char narrow = 2;
	unsigned int buff[sizeof(wide) + sizeof(narrow)];
	buff[0] = 11;
	buff[sizeof(wide)] = 22;
	if (sizeof(buff) != (sizeof(wide) + sizeof(narrow)) * sizeof(unsigned int)) return 1;
	if (buff[0] != 11) return 2;
	if (buff[sizeof(wide)] != 22) return 3;
	return 0;
}

// A fixed array may have static storage; a variable length array may not, so this
// one tells the two apart.
static int fixed_with_static_storage(void) {
	unsigned long wide = 1;
	static int table[sizeof(wide)];
	table[0] = 5;
	return table[0] + (int)sizeof(table);
}

int main(void) {
	int code = bound_from_locals();
	if (code != 0) return code;
	// The table holds one int for each byte of an unsigned long.
	if (fixed_with_static_storage() != 5 + (int)sizeof(unsigned long) * (int)sizeof(int)) return 4;
	return 0;
}
