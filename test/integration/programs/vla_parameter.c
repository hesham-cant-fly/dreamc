// A parameter may be declared with the size of one before it, and the size is
// read again at each call (6.7.5.2, 6.7.5.3p7).
int last(int n, int a[n]) {
	return a[n - 1];
}

int main(void) {
	int v[3] = {4, 5, 7};
	return last(3, v);
}
