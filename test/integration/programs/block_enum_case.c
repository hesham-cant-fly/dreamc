/* An enumerator declared in a block is an integer constant expression, so it can
   label a case (6.6, 6.8.4.2). Code generation works a case value out again after
   the scope is gone, so the symbol found while checking is kept on the name. */
int main(void) {
	enum { RED = 3, GREEN, BLUE };
	int r = 0;

	switch (GREEN) {
	case RED: r = 1; break;
	case GREEN: r = 2; break;
	case BLUE: r = 3; break;
	case 'a': r = 4; break;
	case 1 + 1: r = 5; break;
	}
	if (r != 2) {
		return 1;
	}
	{
		enum { LOW = -1, HIGH = 1 };
		switch (-1) {
		case LOW: r = 10; break;
		case HIGH: r = 11; break;
		}
		if (r != 10) {
			return 2;
		}
	}
	return 0;
}
