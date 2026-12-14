// A complex value is two doubles, so a function takes and returns one the way it
// does any other two eightbyte aggregate.
_Complex double add(_Complex double a, _Complex double b) { return a + b; }

int main(void) {
	_Complex double a, b, c;
	double re, im;
	if (sizeof a != 16) return 1;
	a = 1.0;
	re = *(double *)&a;
	im = *(double *)((char *)&a + 8);
	if (re != 1.0) return 2;
	if (im != 0.0) return 3;
	b = 2.0;
	c = a + b;
	if (*(double *)&c != 3.0) return 4;
	if (*(double *)((char *)&c + 8) != 0.0) return 5;
	a = 3.0;
	b = 4.0;
	c = a * b;
	if (*(double *)&c != 12.0) return 6;
	c = a / b;
	if (*(double *)&c != 0.75) return 7;
	c = b - a;
	if (*(double *)&c != 1.0) return 8;
	if (a == b) return 9;
	if (!(a == a)) return 10;
	re = c;
	if (re != 1.0) return 11;
	if (!c) return 12;
	// (1 + 2i) * (3 + 4i) is -5 + 10i
	a = 1.0;
	*(double *)((char *)&a + 8) = 2.0;
	b = 3.0;
	*(double *)((char *)&b + 8) = 4.0;
	c = a * b;
	if (*(double *)&c != -5.0) return 13;
	if (*(double *)((char *)&c + 8) != 10.0) return 14;
	// (1 + 2i) / (3 + 4i) is 0.44 + 0.08i
	c = a / b;
	if (*(double *)&c != 0.44) return 15;
	if (*(double *)((char *)&c + 8) != 0.08) return 16;
	// (1 + 2i) + (3 + 4i) is 4 + 6i, and the difference is -2 - 2i
	c = a + b;
	if (*(double *)&c != 4.0) return 17;
	if (*(double *)((char *)&c + 8) != 6.0) return 18;
	c = a - b;
	if (*(double *)&c != -2.0) return 19;
	if (*(double *)((char *)&c + 8) != -2.0) return 20;
	if (a == b) return 21;
	c = a;
	if (*(double *)&c != 1.0) return 22;
	if (*(double *)((char *)&c + 8) != 2.0) return 23;
	c = add(a, b);
	if (*(double *)&c != 4.0) return 24;
	if (*(double *)((char *)&c + 8) != 6.0) return 25;
	c = -a;
	if (*(double *)&c != -1.0) return 26;
	if (*(double *)((char *)&c + 8) != -2.0) return 27;
	c = a;
	c += b;
	if (*(double *)&c != 4.0) return 28;
	c -= b;
	if (*(double *)&c != 1.0) return 29;
	return 0;
}
