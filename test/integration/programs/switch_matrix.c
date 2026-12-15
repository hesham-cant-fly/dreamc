/* The switch statement over the shapes that tell a jump table from a chain of
   comparisons: a dense set of cases, a sparse one, a default that is written
   before the cases it catches, a case that falls into the next, a case whose body
   declares a variable, a switch inside a loop and inside another switch, cases on
   char, long and an enumeration, and negative cases (6.8.4.2). Every answer is
   mixed into one number this program returns, so a build of it can be compared
   with one another compiler makes. */

enum colour { red, green, blue, violet };

static long matrix_hash;

static void mix(long value) { matrix_hash = (matrix_hash * 31 + value) & 0xfffffff; }

static long dense(int v) {
	long total = 0;
	switch (v) {
	case 0: total += 1;
	case 1: total += 2;
		break;
	case 2: total += 4; break;
	case 3: total += 8; break;
	case 4: total += 16; break;
	case 5: total += 32; break;
	case 6: total += 64; break;
	case 7: total += 128; break;
	case 8: total += 256; break;
	case 9: total += 512; break;
	default: total += 4096; break;
	}
	return total;
}

static long sparse(int v) {
	switch (v) {
	case -1000: return 1;
	case -1: return 2;
	case 0: return 3;
	case 1: return 4;
	case 100: return 5;
	case 10000: return 6;
	case 1000000: return 7;
	default: return 8;
	}
}

static long default_first(int v) {
	long total = 0;
	switch (v) {
	default: total = 100; break;
	case 1: total = 10; break;
	case 2: total = 20;
	case 3: total = 30; break;
	}
	return total;
}

static long declares(int v) {
	switch (v) {
	case 1: {
		int inner = 5;
		return inner * 2;
	}
	case 2: {
		int inner = 7;
		return inner * 3;
	}
	default:
		return 0;
	}
}

/* A case label inside the body of a loop, which is Duff's device: the switch
   branches into the middle of the loop, so the body is a run of blocks the switch
   can enter at any of (6.8.4.2). */
static long jumped(int n) {
	long total = 0;
	int left = 3;
	switch (n % 3) {
	case 0: do { total += 1;
	case 2:      total += 10;
	case 1:      total += 100;
		} while (--left > 0);
	}
	return total;
}

static long in_loop(int n) {
	long total = 0;
	int i = 0;
	while (i < n) {
		switch (i % 4) {
		case 0: total += 1; break;
		case 1: total += 10; break;
		case 2: total += 100; break;
		default: total += 1000; break;
		}
		i++;
	}
	return total;
}

static long nested(int a, int b) {
	switch (a) {
	case 1:
		switch (b) {
		case 1: return 11;
		case 2: return 12;
		default: return 13;
		}
	case 2:
		switch (b) {
		case 1: return 21;
		default: return 22;
		}
	default:
		return 30;
	}
}

static long on_char(char c) {
	switch (c) {
	case 'a': return 1;
	case 'b': return 2;
	case 'z': return 3;
	default: return 4;
	}
}

static long on_long(long v) {
	switch (v) {
	case 0: return 1;
	case 4294967296L: return 2;
	case -4294967296L: return 3;
	default: return 4;
	}
}

static long on_enum(enum colour c) {
	switch (c) {
	case red: return 1;
	case green: return 2;
	case blue: return 3;
	case violet: return 4;
	}
	return 0;
}

static long on_unsigned(unsigned int v) {
	switch (v) {
	case 0: return 1;
	case 1: return 2;
	case 2147483648u: return 3;
	case 4294967295u: return 4;
	default: return 5;
	}
}

static long empty_cases(int v) {
	switch (v) {
	case 1:
	case 2:
	case 3:
		return 10;
	case 4:
		return 20;
	}
	return 0;
}

int main(void) {
	int i = -2;
	while (i < 12) {
		mix(dense(i));
		mix(sparse(i * 100));
		mix(default_first(i));
		mix(declares(i));
		mix(empty_cases(i));
		i++;
	}
	mix(sparse(-1000));
	mix(sparse(1000000));
	mix(sparse(999));
	mix(in_loop(10));
	mix(jumped(0));
	mix(jumped(1));
	mix(jumped(2));
	mix(jumped(3));
	mix(nested(1, 1));
	mix(nested(1, 5));
	mix(nested(2, 1));
	mix(nested(2, 2));
	mix(nested(7, 7));
	mix(on_char('a'));
	mix(on_char('b'));
	mix(on_char('z'));
	mix(on_char('q'));
	mix(on_long(0));
	mix(on_long(4294967296L));
	mix(on_long(-4294967296L));
	mix(on_long(5));
	mix(on_enum(red));
	mix(on_enum(violet));
	mix(on_unsigned(0));
	mix(on_unsigned(1));
	mix(on_unsigned(2147483648u));
	mix(on_unsigned(4294967295u));
	mix(on_unsigned(7));
	return (int)(matrix_hash % 251);
}
