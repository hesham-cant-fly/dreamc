// A compound assignment is "E1 = E1 op (E2)" with the usual arithmetic
// conversions, so the operation is done in the type the two sides convert to and
// only the result is converted to the object's type (6.5.16.2p3). A floating
// point right side therefore subtracts a half where converting it first would
// subtract one.

static int take(int v) { return v; }

int main(void) {
	int i = 3;
	i -= 1.5;
	if (i != 1) return 1;
	i = 3;
	i += 2.5;
	if (i != 5) return 2;
	i = 3;
	i *= 2.5;
	if (i != 7) return 3;
	i = 7;
	i /= 2.0;
	if (i != 3) return 4;
	unsigned char v = 3;
	float f = -1.5f;
	v -= f;
	if (v != 4) return 5;
	v = 3;
	v -= (1 % 5) * f;
	if (v != 4) return 6;
	char c = 3;
	c += 2.5;
	if (c != 5) return 7;
	unsigned short s = 3;
	s *= 1.5;
	if (s != 4) return 8;
	long l = 3;
	l += 0.5;
	if (l != 3) return 9;
	_Bool b = 0;
	b += 0.5;
	if (b != 1) return 10;
	/* The value of the whole expression is the value stored (6.5.16p3). */
	int j = 3;
	if ((j -= 1.5) != 1) return 11;
	if (take(j -= 0.5) != 0) return 12;
	/* A _Bool keeps 0 or 1 through the stepping operators (6.3.1.2, 6.5.2.4). */
	_Bool flag = 3;
	if (flag != 1) return 13;
	flag++;
	if (flag != 1) return 14;
	++flag;
	if (flag != 1) return 15;
	flag = 1;
	flag--;
	if (flag != 0) return 16;
	flag--;
	if (flag != 1) return 17;
	return 0;
}
