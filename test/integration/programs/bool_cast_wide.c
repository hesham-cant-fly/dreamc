/* Converting to _Bool asks whether the value is zero, so (int)256 is true even
   though its low byte is 0 (6.3.1.2). The x86 backend kept the low byte. */
int main(void) {
	int wide = 256;
	int low = 0x100;
	long big = 4294967296L;
	unsigned char byte = 200;
	_Bool a = (_Bool)wide;
	_Bool b = (_Bool)low;
	_Bool c = (_Bool)big;
	_Bool d = (_Bool)byte;
	_Bool e = (_Bool)(wide & 0x7fffffff);
	_Bool f = (_Bool)0;

	if (a != 1 || b != 1 || c != 1 || d != 1 || e != 1 || f != 0) {
		return 1;
	}
	return 0;
}
