// A case label inside the body of a loop, which is Duff's device: the switch
// branches into the middle of the loop, so the loop body is a run of blocks the
// switch can enter at any of (6.8.4.2). The same shape inside an if body, and
// with a break that leaves the loop from inside it.

int copy(char *to, const char *from, int count) {
	int n = (count + 7) / 8;
	if (count <= 0) return 0;
	switch (count % 8) {
	case 0: do { *to++ = *from++;
	case 7:      *to++ = *from++;
	case 6:      *to++ = *from++;
	case 5:      *to++ = *from++;
	case 4:      *to++ = *from++;
	case 3:      *to++ = *from++;
	case 2:      *to++ = *from++;
	case 1:      *to++ = *from++;
		} while (--n > 0);
	}
	return 1;
}

int pick(int n) {
	int hits = 0;
	switch (n) {
	case 0:
		if (n == 0) {
			hits += 1;
	case 1:
			hits += 10;
		}
		hits += 100;
		break;
	case 2:
		while (hits < 2) {
			hits += 1;
	case 3:
			hits += 20;
			break;
		}
		hits += 200;
		break;
	default:
		hits = -1;
	}
	return hits;
}

int main(void) {
	char from[24];
	char to[24];
	int i, count;
	for (i = 0; i < 24; i++) from[i] = (char)(i + 1);
	for (count = 0; count <= 20; count++) {
		for (i = 0; i < 24; i++) to[i] = 0;
		copy(to, from, count);
		for (i = 0; i < count; i++) if (to[i] != from[i]) return 1;
		for (i = count; i < 24; i++) if (to[i] != 0) return 2;
	}
	if (pick(0) != 111) return 3;
	if (pick(1) != 110) return 4;
	if (pick(2) != 221) return 5;
	if (pick(3) != 220) return 6;
	if (pick(9) != -1) return 7;
	return 0;
}
