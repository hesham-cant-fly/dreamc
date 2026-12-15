// A label names a statement, and a declaration is not one (6.8.1), so this is a
// parse error.
int labelled_declaration(void) {
	here: int value = 1;
	return value;
}
