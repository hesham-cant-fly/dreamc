/* The value of an assignment is the object assigned to, and a long double is
   reached through its address, which is what the expression has to leave behind
   (6.5.16p3). */
int main(void) {
	long double a;
	long double b;
	double d;
	a = 1.5;
	if (a != 1.5) return 1;
	b = 2.25;
	a = b;
	if (a != 2.25) return 2;
	d = 3.5;
	a = d;
	if (a != 3.5) return 3;
	a = 4;
	if (a != 4.0) return 4;
	/* The assignment is an expression: its value is the value it stored. */
	if ((a = 5.5) != 5.5) return 5;
	if (a != 5.5) return 6;
	a += 1.5;
	if (a != 7.0) return 7;
	return 0;
}
