/* 6.8 statements: the shapes that must work. */
int main(void) {
	int total = 0;
	int i;
	/* An empty statement, and a block inside a block. */
	;
	{ int inner = 2; total += inner; }
	/* A declaration after a statement (6.8.2p2, C99). */
	total += 1;
	int later = 3;
	total += later;
	/* if with a pointer, a float and an integer condition. */
	int value = 4;
	int *pointer = &value;
	if (pointer) total += 1;
	if (0.5) total += 1;
	if (value) total += 1;
	/* while and do-while with break and continue. */
	i = 0;
	while (i < 5) {
		i++;
		if (i == 2) continue;
		if (i == 4) break;
		total += i;
	}
	if (i != 4) return 1;
	i = 0;
	do { i++; } while (i < 3);
	if (i != 3) return 2;
	/* for with a declaration in the init, and an empty body. */
	for (int step = 0; step < 3; step++) total += 1;
	for (i = 0; i < 2; i++) ;
	if (i != 2) return 3;
	/* A switch whose body declares a variable before the first case, which is
	   never reached, and a case whose body is a block. */
	switch (value) {
		int never = 0;
		(void)never;
	case 4: {
		int block = 5;
		total += block;
		break;
	}
	default:
		total += 100;
		break;
	}
	/* A label, a goto forward and back, and a goto out of a nested block. */
	i = 0;
again:
	i++;
	if (i < 3) goto again;
	goto forward;
	i = 100;
forward:
	if (i != 3) return 4;
	/* A switch inside a loop, and a loop inside a switch. */
	for (i = 0; i < 3; i++) {
		switch (i) {
		case 0: total += 1; break;
		case 1: continue;
		default: total += 10;
		}
	}
	switch (total > 0) {
	case 1:
		for (i = 0; i < 2; i++) total += 1;
		break;
	default:
		break;
	}
	/* A return in a block, and the value it gives. */
	if (total > 0) { return 0; }
	return 5;
}
