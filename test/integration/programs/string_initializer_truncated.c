// A string that does not fit the array it initializes is cut to the array, with
// no null at the end when there is no room for one. C makes such an initializer a
// constraint, and gcc answers it with a warning and the truncation, which is how a
// header writes text that runs past a one character array, so this does too
// (6.7.8p14).

struct one { char text[1]; };
struct two { int number; char text[2]; };

static char first[1] = "abcdefg";
static char exact[3] = "abc";
static char wide[10] = "abc";
static struct one one = {"abcdefg"};
static struct two two = {5, "abc"};
static unsigned char bytes[1] = "abc";
static signed char signed_bytes[2] = "xyz";

static int local(void) {
	char text[2] = "pqr";
	return text[0] + text[1];
}

int main(void) {
	if (first[0] != 'a') return 1;
	if (exact[0] != 'a' || exact[1] != 'b' || exact[2] != 'c') return 2;
	if (wide[0] != 'a' || wide[1] != 'b' || wide[2] != 'c' || wide[3] != 0) return 3;
	if (one.text[0] != 'a') return 4;
	if (two.text[0] != 'a' || two.text[1] != 'b' || two.number != 5) return 5;
	if (bytes[0] != 'a') return 6;
	if (signed_bytes[0] != 'x' || signed_bytes[1] != 'y') return 7;
	if (local() != 'p' + 'q') return 8;
	return 0;
}
