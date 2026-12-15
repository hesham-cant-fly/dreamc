// An aggregate argument of two eightbytes arrives in registers only when every
// eightbyte of it has a register of its class free; one that would straddle the
// last register and the area of the call goes into the area whole (3.2.3). A
// callee built by gcc reads it there in memory order, so a caller has to lay it
// down that way even when the value it copies has just come back in registers.

struct two_doubles {
	double a;
	double b;
};

struct two_longs {
	long a;
	long b;
};

// The eighth vector register is the last one, so the ninth floating point
// argument of a complex type starts the area.
long complex_after_seven_doubles(double a0, double a1, double a2, double a3,
                                 double a4, double a5, double a6,
                                 _Complex double a7) {
	(void)a0; (void)a1; (void)a2; (void)a3; (void)a4; (void)a5; (void)a6;
	return (long)(((double *)&a7)[0] * 10) + (long)(((double *)&a7)[1] * 100);
}

// The same place, taken by a struct of two doubles instead of a complex value.
long struct_after_seven_doubles(double a0, double a1, double a2, double a3,
                                double a4, double a5, double a6,
                                struct two_doubles a7) {
	(void)a0; (void)a1; (void)a2; (void)a3; (void)a4; (void)a5; (void)a6;
	return (long)(a7.a * 10) + (long)(a7.b * 100);
}

// The sixth integer register is the last one, so a struct of two longs as the
// seventh integer argument starts the area.
long struct_after_six_longs(long a0, long a1, long a2, long a3, long a4,
                            long a5, struct two_longs a6) {
	(void)a0; (void)a1; (void)a2; (void)a3; (void)a4; (void)a5;
	return a6.a * 10 + a6.b * 100;
}

// A struct of two longs that does fit, which the registers carry.
long struct_in_registers(long a0, long a1, long a2, long a3, struct two_longs a4) {
	(void)a0; (void)a1; (void)a2; (void)a3;
	return a4.a * 10 + a4.b * 100;
}

// A complex value built in a variable and one handed back by a call both go
// through the same placement.
_Complex double made(int seed) {
	_Complex double value;
	((double *)&value)[0] = seed + 0.5;
	((double *)&value)[1] = seed + 1.5;
	return value;
}

int main(void) {
	double _Complex z;
	struct two_doubles pair;
	struct two_longs longs;
	((double *)&z)[0] = 7.5;
	((double *)&z)[1] = 8.5;
	// 7.5 * 10 + 8.5 * 100, with the halves the way round memory puts them.
	if (complex_after_seven_doubles(1, 2, 3, 4, 5, 6, 7, z) != 925) return 1;
	if (complex_after_seven_doubles(1, 2, 3, 4, 5, 6, 7, made(7)) != 925) return 2;
	pair.a = 3.5;
	pair.b = 4.5;
	if (struct_after_seven_doubles(1, 2, 3, 4, 5, 6, 7, pair) != 485) return 3;
	longs.a = 6;
	longs.b = 7;
	if (struct_after_six_longs(1, 2, 3, 4, 5, 6, longs) != 760) return 4;
	if (struct_in_registers(1, 2, 3, 4, longs) != 760) return 5;
	return 0;
}
