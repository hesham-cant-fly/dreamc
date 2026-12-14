/* Initializer shapes that mix what a braced list can hold: an address, a string
   literal with the braces left off, a nested list inside a designated item, and
   an aggregate whose first member is a pointer (6.7.8). */
struct S { char name[4]; int n; double d; int v[2]; };
struct P { int *p; int n; };
struct L { char name[2]; int v[2]; };

int y = 7;
int z = 9;

struct S global_designated = {.n = 5, .name = "ab", .d = 2.5, .v = {1, 2}};
struct S global_elided = {"cd", 3, 1.5, {4, 5}};
struct P global_pointer = {&y, 1};
struct P global_pointer_designated = {.n = 2, .p = &z};
int numbers[4] = {[2] = 5, 6};
char words[2][4] = {"ab", "cd"};

int main(void) {
	struct S local_designated = {.n = 5, .name = "ab", .d = 2.5, .v = {1, 2}};
	struct S local_elided = {"cd", 3, 1.5, {4, 5}};
	struct P local_pointer = {&y, 1};
	struct L local_list = {.name = "ef", .v = {6, 7}};
	int local_numbers[4] = {[2] = 5, 6};
	if (global_designated.n != 5) return 1;
	if (global_designated.name[1] != 'b' || global_designated.name[2] != 0) return 2;
	if (global_designated.d != 2.5) return 3;
	if (global_designated.v[1] != 2) return 4;
	if (global_elided.name[1] != 'd' || global_elided.n != 3) return 5;
	if (global_elided.d != 1.5 || global_elided.v[0] != 4) return 6;
	if (*global_pointer.p != 7 || global_pointer.n != 1) return 7;
	if (*global_pointer_designated.p != 9 || global_pointer_designated.n != 2) return 8;
	if (numbers[2] != 5 || numbers[3] != 6 || numbers[0] != 0) return 9;
	if (words[0][1] != 'b' || words[1][0] != 'c' || words[1][2] != 0) return 10;
	if (local_designated.n != 5 || local_designated.name[0] != 'a') return 11;
	if (local_designated.d != 2.5 || local_designated.v[1] != 2) return 12;
	if (local_elided.name[0] != 'c' || local_elided.n != 3 || local_elided.v[1] != 5) return 13;
	if (*local_pointer.p != 7 || local_pointer.n != 1) return 14;
	if (local_list.name[0] != 'e' || local_list.name[1] != 'f') return 15;
	if (local_list.v[0] != 6 || local_list.v[1] != 7) return 16;
	if (local_numbers[2] != 5 || local_numbers[3] != 6) return 17;
	return 0;
}
