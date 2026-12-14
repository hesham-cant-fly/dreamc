/* A return statement converts its value as if by assignment (6.8.6.4p3). */
double from_int(int a, int b) { return a == b; }
double from_char(char c) { return c; }
int from_double(double d) { return d; }
double from_float(float f) { return f; }
float to_float(double d) { return d; }
_Bool to_bool(double d) { return d; }
unsigned char to_uchar(int i) { return i; }
double nested(int a) { return a < 3 ? a : 4; }
int main(void) {
	if (from_int(2, 2) != 1.0) return 1;
	if (from_int(2, 3) != 0.0) return 2;
	if (from_char('A') != 65.0) return 3;
	if (from_double(2.75) != 2) return 4;
	if (from_float(1.5f) != 1.5) return 5;
	if (to_float(0.25) != 0.25f) return 6;
	if (to_bool(0.0) != 0) return 7;
	if (to_bool(-1.5) != 1) return 8;
	if (to_uchar(300) != 44) return 9;
	if (nested(2) != 2.0) return 10;
	if (nested(9) != 4.0) return 11;
	return 0;
}
