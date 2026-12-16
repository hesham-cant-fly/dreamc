// A switch whose cases are dense jumps through a table of case labels, and one
// whose cases are sparse compares them one by one. Both have to give the same
// answers: the value of a case, the value with no case, a value outside the range
// of the table, arms that fall into the next, negative cases, and a switch with no
// default at all (6.8.4.2).

static int dense(int op) {
	switch (op) {
	case 0: return 100;
	case 1: return 101;
	case 2: return 102;
	case 3: return 103;
	case 4: return 104;
	case 5: return 105;
	case 7: return 107;
	default: return -1;
	}
}
static int sparse(int x) {
	switch (x) {
	case 1: return 11;
	case 1000: return 22;
	case 1000000: return 33;
	case -5000: return 44;
	default: return 0;
	}
}
static int fallthrough(int x) {
	int total = 0;
	switch (x) {
	case 1: total += 1;
	case 2: total += 2;
	case 3: total += 3; break;
	case 4: total += 4;
	default: total += 100;
	}
	return total;
}
static int negative(int x) {
	switch (x) {
	case -3: return 1;
	case -2: return 2;
	case -1: return 3;
	case 0: return 4;
	case 1: return 5;
	default: return 6;
	}
}
static int nodefault(int x) {
	int r = 7;
	switch (x) {
	case 10: r = 1; break;
	case 11: r = 2; break;
	case 12: r = 3; break;
	case 13: r = 4; break;
	case 14: r = 5; break;
	}
	return r;
}
int main(void) {
	int i, bad = 0;
	for (i = -2; i < 10; i += 1) {
		int want = (i >= 0 && i <= 5) ? 100 + i : (i == 7 ? 107 : -1);
		if (dense(i) != want) bad += 1;
	}
	if (sparse(1) != 11 || sparse(1000) != 22 || sparse(1000000) != 33 || sparse(-5000) != 44 || sparse(2) != 0) bad += 2;
	if (fallthrough(1) != 6) bad += 4;
	if (fallthrough(3) != 3) bad += 8;
	if (fallthrough(4) != 104) bad += 16;
	if (fallthrough(9) != 100) bad += 32;
	for (i = -3; i <= 1; i += 1) if (negative(i) != i + 4) bad += 64;
	if (nodefault(11) != 2 || nodefault(99) != 7) bad += 128;
	return bad;
}
