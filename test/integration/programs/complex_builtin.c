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
	return total % 251;
}
