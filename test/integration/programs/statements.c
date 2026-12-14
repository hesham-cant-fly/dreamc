/* Statements (6.8): a switch nested in a switch with its own break, a case label
   inside a block, a switch whose labels share a body, a for with no header at all,
   continue inside a switch inside a loop, and a do that runs once. The exit code
   is the first check that fails, and gcc agrees on every one of them. */
int nested(int x, int y) {
	int total = 0;
	switch (x) {
	case 1: {
		switch (y) {
		case 1: total += 10; break;
		case 2: total += 20;
		default: total += 30;
		}
		total += 1;
		break;
	}
	case 2: {
		total += 100;
	}
	case 3: {
		total += 200;
		break;
	}
	default: total += 1000;
	}
	return total;
}

int labels(int x) {
	int total = 0;
	switch (x) {
	case 0:
	case 1:
		total = 1;
		{
		case 2:
			total += 2;
		}
		break;
	case 3: total = 3;
	}
	return total;
}

int loops(void) {
	int i = 0, total = 0;
	for (;;) {
		if (i >= 5) break;
		if (i == 2) { i++; continue; }
		total += i;
		i++;
	}
	do { total++; } while (0);
	while (total < 20) total += 2;
	return total;
}

int main(void) {
	if (nested(1, 1) != 11) return 1;
	if (nested(1, 2) != 51) return 2;
	if (nested(2, 0) != 300) return 3;
	if (nested(3, 0) != 200) return 4;
	if (nested(9, 0) != 1000) return 5;
	if (nested(1, 0) != 31) return 11;
	if (nested(2, 1) != 300) return 12;
	if (labels(0) != 3) return 6;
	if (labels(2) != 2) return 7;
	if (labels(3) != 3) return 8;
	if (labels(9) != 0) return 10;
	if (loops() != 21) return 9;
	return 0;
}
