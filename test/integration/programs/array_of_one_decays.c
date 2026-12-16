// A struct holds text that runs past the end of a one character array, which is
// how a string header is written, and the array still stands for a pointer to its
// first character when it is stepped along: "s->text + 2" is an address and not a
// value of the character type (6.3.2.1, 6.5.6). An arithmetic result is cut back
// to the type it was made in, and a pointer has no width to be cut to.

struct text { int hash; char chars[1]; };
struct numbers { int pad; int one[1]; };

static char storage[16] = {0, 0, 0, 0, '_', '_', 'i', 'n', 'd', 'e', 'x', 0};
static struct numbers numbers = {0, {7}};

int main(void) {
	struct text *t = (struct text *)storage;
	const char *name = t->chars + 2;
	int *second;
	if (name[0] != 'i') return 1;
	if (name[1] != 'n') return 2;
	if (name != t->chars + 2) return 3;
	if (t->chars + 2 - t->chars != 2) return 4;
	second = numbers.one + 1;
	if (second - numbers.one != 1) return 5;
	if (numbers.one + 0 != &numbers.one[0]) return 6;
	return 0;
}
