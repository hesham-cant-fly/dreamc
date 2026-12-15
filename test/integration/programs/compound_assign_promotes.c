/* A compound assignment adds in the type both sides are promoted to, then
   converts the result to the object, so "v += 4294967295u" on a _Bool adds in
   unsigned int where the sum is 0 (6.5.16.2p3, 6.3.1.8). */
int main(void) {
	_Bool flag = 1;
	unsigned char byte = 200;
	unsigned int wide = 1;
	int narrow = 2147483647;
	long big = 4294967296L;

	flag += 4294967295u;
	if (flag != 0) {
		return 1;
	}
	byte += 4294967295u;
	if (byte != 199) {
		return 2;
	}
	wide += 4294967295u;
	if (wide != 0) {
		return 3;
	}
	narrow += 1;
	if (narrow != -2147483647 - 1) {
		return 4;
	}
	big += 1;
	if (big != 4294967297L) {
		return 5;
	}
	return 0;
}
