// A real number that initializes a complex object gives its real part and leaves
// the imaginary part zero (6.7.8p11).
int main(void) {
	_Complex double zero = 0;
	_Complex double two = 2.5;
	_Complex double sum = two + 1.5;
	if ((int)zero != 0) {
		return 1;
	}
	if ((int)two != 2) {
		return 2;
	}
	if ((int)sum != 4) {
		return 3;
	}
	return 7;
}
