// An enumerator used as a value, in an expression and in a switch.
enum colour { red = 2, green = red + 3, blue };

int main(void) {
	int n = green;
	switch (n) {
	case blue: return 0;
	case green: n += blue;
	default: break;
	}
	return n;
}
