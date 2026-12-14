// A complex value is two doubles, so a function takes and returns one the way it
// does any other two eightbyte aggregate.
_Complex double add(_Complex double a, _Complex double b) { return a + b; }

// _Complex float holds two floats, so its imaginary half sits at 4 bytes.
int complex_float(void) {
	_Complex float z, w;
	if (sizeof z != 8) return 1;
	z = 1.0f;
	*(float *)((char *)&z + 4) = 2.0f;
	w = 3.0f;
	*(float *)((char *)&w + 4) = 4.0f;
	z = z * w;
	if (*(float *)&z != -5.0f) return 2;
	if (*(float *)((char *)&z + 4) != 10.0f) return 3;
	z = z / w;
	if (*(float *)&z != 1.0f) return 4;
	if (*(float *)((char *)&z + 4) != 2.0f) return 5;
	return 0;
}

// _Complex long double holds two 16 byte reals, so the imaginary half is at 16.
int complex_long_double(void) {
	_Complex long double z, w;
	if (sizeof z != 32) return 1;
	z = 2.0L;
	w = 3.0L;
	z = z * w;
	// A complex number is equal to a real one when its real part is that number
	// and its imaginary part is zero (6.5.9).
	if (z != 6.0L) return 2;
	// The parts of a complex long double are kept as 80 bit values in the layout,
	// but the arithmetic on them is done in double precision by this backend.
	if (z * 1.0L != 6.0L) return 3;
	return 0;
}

// A complex value compared with a real one: the real is the real half and the
// imaginary half is zero, so the two are equal when the imaginary half is zero and
// the real halves agree (6.5.9).
int complex_against_real(void) {
	_Complex double z;
	_Complex float f;
	z = 5.0;
	if (z != 5.0) return 1;
	if (!(z == 5.0)) return 2;
	if (z != 5) return 3;
	if (5.0 != z) return 4;
	// With a non zero imaginary half it is not equal to the real, and the value is
	// true.
	z = 1.0;
	*(double *)((char *)&z + 8) = 2.0;
	if (z == 1.0) return 5;
	if (!z) return 6;
	f = 3.5f;
	if (f != 3.5f) return 8;
	if (f == 4.5f) return 9;
	return 0;
}

// The same comparison inside a function that is handed the value in the caller's
// area, which is where a complex argument that does not fit in the registers goes.
int complex_argument_compared(int a, int b, int c, int d, int e, int f, _Complex double z) {
	if (a + b + c + d + e + f != 21) return 1;
	if (z != 5.0) return 2;
	if (!(z == 5.0)) return 3;
	return 0;
}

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
	if (complex_float() != 0) return 30;
	if (complex_long_double() != 0) return 31;
	if (complex_against_real() != 0) return 32;
	a = 5.0;
	if (complex_argument_compared(1, 2, 3, 4, 5, 6, a) != 0) return 33;
	return 0;
}
