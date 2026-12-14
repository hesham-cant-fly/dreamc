// The initial value of an object with static storage duration has to be a
// constant (6.7.8p4): an object is not one, though its address is.
int counter;
int copy = counter;
int main(void) {
	return 0;
}
