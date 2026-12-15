// Rules from 6.8: a label may stand on an empty statement, a switch matches a value
// wider than thirty two bits, continue reaches the loop through a switch inside it,
// and a do-while takes continue back to its condition (6.8.1, 6.8.4, 6.8.5).
int classify(int v) {
	switch (v) {
	case 0:
		return 10;
	case 1:
	case 2:
		return 20;
	default:
		break;
	}
	return 30;
}

int main(void) {
	int i = 0;
loop:
	i++;
	if (i < 3) goto loop;
	if (i != 3) return 1;
	goto done;
	return 2;
done:
	;
	if (classify(0) != 10) return 3;
	if (classify(2) != 20) return 4;
	if (classify(9) != 30) return 5;
	int r = 0;
	switch (5) {
	case 5:
		r = 1;
	case 6:
		r += 2;
		break;
	default:
		r = 99;
	}
	if (r != 3) return 6;
	long long big = 5000000000LL;
	int wide = 0;
	switch (big) {
	case 5000000000LL:
		wide = 1;
		break;
	case -1:
		wide = 2;
		break;
	}
	if (wide != 1) return 7;
	int total = 0;
	for (int k = 0; k < 3; k++) {
		switch (k) {
		case 0:
			continue;
		case 1:
			total += 1;
			break;
		default:
			break;
		}
		total += 10;
	}
	if (total != 21) return 8;
	int m = 0;
	do {
		m++;
		if (m == 2) continue;
	} while (m < 4);
	if (m != 4) return 9;
	{} ;
	if (0) { } else if (1) { } else { return 10; }
	// A case label may stand inside a block of the switch body, and the switch may
	// own the statement after it (6.8.4.2).
	int nested = 0;
	switch (2) {
		{
		case 2:
			nested = 1;
			break;
		}
	}
	if (nested != 1) return 11;
	int bare = 0;
	switch (2)
	case 2:
		bare = 5;
	if (bare != 5) return 12;
	// A compound assignment steps a pointer by whole elements too (6.5.14).
	int values[3] = {1, 2, 3};
	int *cursor = values;
	cursor += 1;
	if (*cursor != 2) return 13;
	cursor -= 1;
	if (*cursor != 1) return 14;
	return 0;
}
