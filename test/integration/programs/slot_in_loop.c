// A slot the compiler makes for a temporary is made once, on entry to the
// function, and not once for each pass through the loop the temporary is written
// in: the room a slot takes from the stack is given back when the function
// returns, so a loop that made one per pass would run the stack out long before
// it finished. The sum below is 5000000 * 5000000, which the loop only reaches
// when it is a loop and not a slow leak of the stack.

struct pair { long a, b; };

static long sum(struct pair p) { return p.a + p.b; }

int main(void) {
	long total = 0;
	long i;
	for (i = 0; i < 5000000; i += 1) {
		struct pair p = { i, i + 1 };
		total += sum(p);
	}
	if (total != 25000000000000L) return 1;
	return 0;
}
