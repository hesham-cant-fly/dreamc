/* An object with static storage duration declared in a block keeps its value
   between calls, starts with the value its declaration gives it, and shadows a
   file scope object of the same name (6.2.2p4, 6.2.4p3). */
static int hidden = 3;

int counter(void) {
	static int n = 10;
	n++;
	return n;
}

int shadow(void) {
	static int hidden = 5;
	return hidden;
}

int table_sum(void) {
	static int v[3] = {1, 2, 3};
	return v[0] + v[1] + v[2];
}

int text(void) {
	static char name[4] = "ab";
	return name[0] + name[1] + name[2];
}

int main(void) {
	if (counter() != 11) return 1;
	if (counter() != 12) return 2;
	if (shadow() != 5) return 3;
	if (hidden != 3) return 4;
	if (table_sum() != 6) return 5;
	if (text() != 195) return 6;
	return 0;
}
