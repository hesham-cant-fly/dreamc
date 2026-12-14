/* _Alignas on an object with automatic storage duration, past the sixteen bytes
   the stack itself gives: the frame keeps the room and the address is worked out
   in the prologue, so an object lands on the boundary it asked for whatever %rbp
   turned out to be (6.7.5). Objects with static storage duration already did. */
typedef unsigned long size_t;

_Alignas(64) int global64;

struct rec {
	int a;
	int b;
};

int fill(struct rec *r) {
	r->a = 5;
	r->b = 6;
	return r->a + r->b;
}

int scalars(void) {
	_Alignas(64) int a;
	_Alignas(32) char buf[3];
	_Alignas(64) double d;
	_Alignas(128) int wide;
	int plain = 7;
	a = 1;
	buf[0] = 2;
	d = 3.5;
	wide = 4;
	if ((size_t)&a % 64 != 0) return 1;
	if ((size_t)buf % 32 != 0) return 2;
	if ((size_t)&d % 64 != 0) return 3;
	if ((size_t)&wide % 128 != 0) return 4;
	if ((size_t)&global64 % 64 != 0) return 5;
	if (a != 1 || buf[0] != 2 || wide != 4 || d != 3.5) return 6;
	if (plain != 7) return 7;
	return 0;
}

int aggregates(void) {
	_Alignas(64) int grid[4] = {1, 2, 3, 4};
	_Alignas(32) struct rec pair = {7, 8};
	_Alignas(64) struct rec other;
	_Alignas(128) char text[8] = "hi";
	int sum = fill(&other);
	if ((size_t)grid % 64 != 0) return 1;
	if ((size_t)&pair % 32 != 0) return 2;
	if ((size_t)&other % 64 != 0) return 3;
	if ((size_t)text % 128 != 0) return 4;
	if (grid[0] != 1 || grid[3] != 4) return 5;
	if (pair.a != 7 || pair.b != 8) return 6;
	if (sum != 11 || other.a != 5 || other.b != 6) return 7;
	if (text[0] != 'h' || text[1] != 'i' || text[2] != 0) return 8;
	return 0;
}

int main(void) {
	int code = scalars();
	if (code != 0) return code;
	code = aggregates();
	if (code != 0) return 16 + code;
	return 0;
}
