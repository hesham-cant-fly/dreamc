double average(int a, int b) {
	return (a + b) / 2.0;
}

float scale(float x, float y) {
	return x * y;
}

int main(void) {
	double d = average(3, 4);
	float f = scale(1.5f, 2.0f);
	int n = (int)(d * 2.0);
	double sum = 0.0;
	for (int i = 0; i < 3; i++) {
		sum += 1.5;
	}
	if (d > 3.0 && f < 4.0) {
		return n + (int)sum;
	}
	return 1;
}
