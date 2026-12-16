// An enumerator in the initializer of an object with static storage duration is the
// value it stands for, and not the address of a symbol (6.7.8p4).

enum { FIRST = 8, SECOND = 3 };

static int values[] = { FIRST, SECOND, FIRST + SECOND };
static const char *names[] = { "a", "b" };

int main(void) {
	int total = values[0] + values[1] + values[2];
	total += names[1][0] - 'b';
	return total % 251;
}
