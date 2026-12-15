/* An operation on float values is rounded to float (6.3.1.1p2), so the exact
   result is not kept at double precision: 1.0f / 3.0f is 0.3333333432674408 and
   2^24 + 1 is 2^24, however wide the register is. */
int main(void) {
	float third = 1.0f / 3.0f;
	double wide = third;
	float big = 16777216.0f;
	float step = big + 1.0f;
	float tenth = 0.1f;
	float fifth = 0.2f;
	float sum = tenth + fifth;

	if (wide != 0.3333333432674408) {
		return 1;
	}
	if (step != 16777216.0f) {
		return 2;
	}
	if (sum != 0.30000001192092896) {
		return 3;
	}
	return 0;
}
