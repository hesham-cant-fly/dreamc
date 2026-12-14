// A label belongs to one function: two functions may use the same name, and the
// labels the compiler makes for them must not collide (6.2.3p1).
int first(void) {
	goto done;
	done:
	return 7;
}

int second(void) {
	goto done;
	done:
	return 0;
}

int main(void) {
	return first() + second();
}
