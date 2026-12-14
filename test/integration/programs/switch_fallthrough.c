// Falling out of a case runs the next one, the default may sit in the middle of
// a switch, a break leaves the switch and not the loop around it, and a switch
// may hold another one.
int main(void) {
	int n = 0;
	switch (1) {
	case 1: n += 1;
	case 2: n += 2;
		break;
	default: n = 100;
	}
	switch (2) {
	case 1: n = 50; break;
	default: n += 4;
	case 3: n += 8; break;
	}
	switch (9) {
	case 1: n = 0;
	}
	for (int i = 0; i < 3; i++) {
		switch (i) {
		case 1: continue;
		default: n += 1;
		}
		n += 10;
	}
	switch (n) {
	case 37:
		n = 0;
		switch (2) {
		case 2: n = 3; break;
		default: n = 9;
		}
		break;
	default: n = 1;
	}
	return n;
}
