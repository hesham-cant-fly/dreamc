// goto jumps forward, out of a loop and into one, and the code it jumps over
// never runs.
int main(void) {
	int n = 0;
	goto middle;
	n = 100;
middle:
	n += 1;
	for (int i = 0; i < 3; i++) {
		for (int j = 0; j < 3; j++) {
			if (j == 1) {
				goto done;
			}
			n += 1;
		}
	}
	n = 100;
done:
	n += 2;
	int i = 0;
	goto in;
	while (i < 3) {
	in:
		i += 1;
		n += 1;
	}
	return n;
}
