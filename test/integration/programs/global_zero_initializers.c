// A zero written in a braced initializer of a global object is a value of the
// object's own type, and takes the room of that type: the null pointer constant
// is an address only where a pointer is what is being written (6.3.2.3, 6.7.8p4).
// A zero written as an address would take eight bytes and shift everything after
// it.

static const char letters[5] = {0, 'b', 0, 0, 'e'};
static const int numbers[5] = {1, 0, 2, 3, 4};
static const int leading[6] = {0, 0, 0, 5, 6, 7};
static const int plain[4] = {1, 2, 3, 4};

struct pair { int first; int second; };

static const struct pair pairs[3] = {{0, 1}, {2, 0}, {0, 0}};

static int *const nothing = 0;
static const char *const empty = 0;

int main(void) {
	if (letters[0] != 0 || letters[1] != 'b' || letters[2] != 0 || letters[3] != 0) return 1;
	if (letters[4] != 'e') return 2;
	if (numbers[0] != 1 || numbers[1] != 0 || numbers[2] != 2) return 3;
	if (numbers[3] != 3 || numbers[4] != 4) return 4;
	if (leading[0] != 0 || leading[1] != 0 || leading[2] != 0) return 5;
	if (leading[3] != 5 || leading[4] != 6 || leading[5] != 7) return 6;
	if (plain[0] != 1 || plain[3] != 4) return 7;
	if (pairs[0].first != 0 || pairs[0].second != 1) return 8;
	if (pairs[1].first != 2 || pairs[1].second != 0) return 9;
	if (pairs[2].first != 0 || pairs[2].second != 0) return 10;
	if (nothing != 0 || empty != 0) return 11;
	return 0;
}
