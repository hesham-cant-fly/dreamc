// A designator chain reaches into a nested aggregate: an element of an element,
// and a member of a member (6.7.8).
struct In {
	int x;
	int y;
};

struct S {
	int a;
	struct In in;
};

int matrix[2][2] = {[1][0] = 5};
struct S global = {.in.y = 4, .a = 1};
/* An item with no designator after one that has it carries on from the place the
   designator named (6.7.8p17). */
int after[4] = {[2] = 5, 6};
struct S after_member = {.in = {1, 2}, .a = 3};

int main(void) {
	int local[2][2] = {[1][0] = 7};
	struct S s = {.in.y = 9, .a = 2};
	if (matrix[1][0] != 5) return 8;
	if (matrix[0][0] != 0) return 9;
	if (global.a != 1) return 10;
	if (global.in.y != 4) return 11;
	if (local[0][0] != 0) return 1;
	if (local[1][0] != 7) return 5;
	if (s.a != 2) return 6;
	if (s.in.y != 9) return 7;
	if (after[2] != 5) return 12;
	if (after[3] != 6) return 13;
	if (after[0] != 0 || after[1] != 0) return 14;
	if (after_member.a != 3) return 15;
	if (after_member.in.x != 1 || after_member.in.y != 2) return 16;
	{
		int local_after[4] = {[2] = 5, 6};
		struct S local_member = {.in = {1, 2}, .a = 3};
		if (local_after[2] != 5 || local_after[3] != 6) return 17;
		if (local_after[0] != 0) return 18;
		if (local_member.a != 3) return 19;
		if (local_member.in.x != 1 || local_member.in.y != 2) return 20;
	}
	return 0;
}
