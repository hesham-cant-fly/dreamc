// An _Atomic object is read and written as one operation: a compound assignment
// and ++ or -- are one locked instruction, retried if another thread got there
// first. There are no threads here, so the checks are about the values.
int main(void) {
	_Atomic int a = 10;
	_Atomic(long) b = 5;
	_Atomic char c = 100;
	if (a != 10) return 1;
	a += 5;
	if (a != 15) return 2;
	a -= 3;
	if (a != 12) return 3;
	if (a++ != 12) return 4;
	if (a != 13) return 5;
	if (++a != 14) return 6;
	if (--a != 13) return 7;
	if (a-- != 13) return 8;
	if (a != 12) return 9;
	b *= 3;
	if (b != 15) return 10;
	b /= 3;
	if (b != 5) return 11;
	b <<= 2;
	if (b != 20) return 12;
	b |= 3;
	if (b != 23) return 13;
	b &= 7;
	if (b != 7) return 14;
	b ^= 1;
	if (b != 6) return 15;
	c += 5;
	if (c != 105) return 16;
	c -= 100;
	if (c != 5) return 17;
	return 0;
}
