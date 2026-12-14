/* Bit-fields: unsigned and signed fields sharing one storage unit, and a
   value too wide for its field being truncated (6.7.2.1). */
struct bits { unsigned a : 3; unsigned b : 5; int c : 4; };
int main(void) {
	struct bits f;
	f.a = 5;
	f.b = 17;
	f.c = -3;
	if (f.a != 5) return 1;
	if (f.b != 17) return 2;
	if (f.c != -3) return 3;
	f.a = 9;
	if (f.a != 1) return 4;
	if (f.b != 17) return 5;
	if (sizeof(struct bits) != 4) return 6;
	return 0;
}
