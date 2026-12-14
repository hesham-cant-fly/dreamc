/* Hexadecimal floating constants: a significand in hex and a binary exponent
   after 'p' (6.4.4.2). */
int main(void) {
	double a = 0x1p3;
	if (a != 8.0) return 1;
	double b = 0x1.8p1;
	if (b != 3.0) return 2;
	double c = 0x.8p4;
	if (c != 8.0) return 3;
	float d = 0x1.fp0f;
	if (d != 1.9375f) return 4;
	double e = 0x1p-2;
	if (e != 0.25) return 5;
	return 0;
}
