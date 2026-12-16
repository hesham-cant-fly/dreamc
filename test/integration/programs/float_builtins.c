// The infinity and the NaN of a floating type are constants the compiler makes:
// <math.h> asks for them by name because C has no spelling for either (7.12), and
// they are constants, so an object with static storage duration may start with one.

static double big[] = { __builtin_inf(), __builtin_nan("") };
static float small = __builtin_inff();

int main(void) {
	int total = 0;
	if (__builtin_inf() > 1e308) total += 1;
	if (__builtin_nan("") != __builtin_nan("")) total += 2;
	if (small == __builtin_inff()) total += 4;
	if (big[0] > 1e308) total += 8;
	if (big[1] != big[1]) total += 16;
	if (-__builtin_inf() < -1e308) total += 32;
	if (__builtin_inf() != __builtin_inf()) total += 100;
	return total;
}
