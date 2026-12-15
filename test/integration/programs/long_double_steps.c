// The stepping operators on a long double, which is a value of the x87 in both
// backends: the object goes up or down by one and the expression is worth the
// value before it or after it (6.5.2.4, 6.5.3.1).

int main(void) {
	long double v = 1.5L;
	v++;
	if (v != 2.5L) return 1;
	++v;
	if (v != 3.5L) return 2;
	v--;
	if (v != 2.5L) return 3;
	long double was = v++;
	if (was != 2.5L) return 4;
	if (v != 3.5L) return 5;
	was = v--;
	if (was != 3.5L) return 6;
	if (v != 2.5L) return 7;
	/* A _Bool stays 0 or 1 through a bitwise compound assignment (6.3.1.2). */
	_Bool flag = 3;
	flag |= (unsigned int)-4;
	if (flag != 1) return 8;
	flag = 1;
	flag &= 0;
	if (flag != 0) return 9;
	return 0;
}
