// Statement constraints (6.8): a jump into the scope of a variable length array,
// a case value repeated, a break with nothing to leave, and a case outside a
// switch.
int jump_into_vla(void) {
	int n = 2;
	goto inside;
	int a[n];
inside:
	return 0;
}

int repeated_case(int x) {
	switch (x) {
	case 1: return 1;
	case 1: return 2;
	}
	return 0;
}

int leaving_nothing(void) {
	break;
	return 0;
}

int case_alone(void) {
	case 1: return 0;
}
