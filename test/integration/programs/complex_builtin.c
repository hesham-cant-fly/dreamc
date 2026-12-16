// __builtin_complex builds a complex value from a real part and an imaginary part,
// which is how <complex.h> writes CMPLX (7.3). Converting a complex value to a real
// type takes its real part (6.3.1.7).

int main(void) {
	double _Complex z = __builtin_complex(3.0, 4.0);
	double _Complex square = z * z;
	// Turning the value a quarter turn brings the imaginary part to the real one.
	double _Complex turned = square * __builtin_complex(0.0, -1.0);
	int total = 0;
	total += (int)(double)z;
	total += (int)(double)square;
	total += (int)(double)turned;
	float _Complex small = __builtin_complex(1.5f, -2.5f);
	total += (int)(double)small;
	total += (int)(double)(small * __builtin_complex(0.0f, -1.0f));
	// A float complex object starting from a double complex value has its halves
	// converted, not copied (6.3.1.5): <complex.h> builds a double complex whatever
	// the arguments of CMPLX are, so this conversion is on the way to every float
	// complex object a header makes.
	double _Complex wide = __builtin_complex(1.5, -2.5);
	float _Complex narrow = wide;
	total += (int)(double)narrow;
	total += (int)(double)(narrow * __builtin_complex(0.0f, -1.0f));
	return total % 251;
}
