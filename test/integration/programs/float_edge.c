// Floating point values at the edges of what a type holds: the smallest denormal,
// negative zero, the infinities and the not-a-number that comes out of them, the
// values a conversion cannot keep, and the same expressions worked out while the
// program is compiled and while it runs (6.3.1.5, 6.3.1.8, 6.4.4.2, 6.5.2.1).

static double denormal = 4.9406564584124654e-324;
static float float_denormal = 1.40129846e-45f;
static double infinite = 0x1p1024;
static double folded_third = 1.0 / 3.0;
static double hex_float = 0x1.8p3;

int main(void) {
	// The smallest denormal is above zero and doubling it makes it bigger.
	if (!(denormal > 0.0)) return 1;
	if (!(denormal * 2.0 > denormal)) return 2;
	if (!(float_denormal > 0.0f)) return 3;
	// Negative zero compares equal to zero but divides as a negative number.
	double negative_zero = -0.0;
	if (negative_zero != 0.0) return 4;
	if (!(1.0 / negative_zero < 0.0)) return 5;
	if (!(1.0 / 0.0 > 0.0)) return 6;
	// An infinity is above every value, and only an infinity makes a not-a-number
	// by subtracting itself.
	if (!(infinite > 1e308)) return 7;
	if (infinite != infinite) return 8;
	if (infinite + 1.0 != infinite) return 9;
	double not_a_number = infinite - infinite;
	if (not_a_number == not_a_number) return 10;
	if (!(not_a_number < 1.0 && not_a_number > -1.0 ? 0 : 1)) return 11;
	// A double holds a float exactly, and 0.1f is not 0.1.
	float tenth = 0.1f;
	if ((double)tenth == 0.1) return 12;
	if ((float)(double)tenth != tenth) return 13;
	// 2^53 + 1 is not a value a double can hold, so it rounds down to 2^53.
	double big = 9007199254740993.0;
	if ((long)big != 9007199254740992L) return 14;
	int round_trip = 16777217;
	float as_float = round_trip;
	if ((int)as_float != 16777216) return 15;
	// The same division, folded and run.
	double third = 1.0 / 3.0;
	if (third != folded_third) return 16;
	if (hex_float != 12.0) return 17;
	// A float overflows to an infinity and underflows to zero.
	float overflowed = 1e38f * 10.0f;
	if (!(overflowed > 1e38f)) return 18;
	double underflowed = 1e-320 * 1e-10;
	if (underflowed != 0.0) return 19;
	return 0;
}
