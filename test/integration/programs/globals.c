// Global variables: one with an initial value, one without.
int counter = 5;
int spare;

int bump(void) {
	counter = counter + 1;
	return counter;
}

int main(void) {
	spare = 10;
	bump();
	bump();
	return counter + spare;
}
