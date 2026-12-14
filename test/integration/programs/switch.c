// switch with fallthrough, case and default.
int classify(int n) {
	switch (n) {
	case 0:
		return 100;
	case 1:
	case 2:
		return 20;
	default:
		return 3;
	}
}

int main(void) {
	return classify(0) + classify(2) + classify(9);
}
