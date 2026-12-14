/* A designator that names a place inside a nested aggregate, followed by items
   with no designator of their own: the items carry on from the place the
   designator named, filling the rest of the sub-aggregate first and then going on
   in the one that holds it (6.7.8p17, p20). Objects with static storage duration
   and automatic ones are walked the same way, so both are checked here. */
struct pair {
	int a[2];
	int b;
};

struct inner {
	int x;
	int y;
};

struct outer {
	struct inner in;
	int z;
};

struct pair global_pair = {.a[0] = 1, 2};
int global_matrix[2][2] = {[1][0] = 5, 6};
struct outer global_outer = {.in.x = 1, 2, 3};
int global_sized[] = {[2] = 7, 8};
char global_words[2][4] = {"ab", "cd"};
int global_plain[2][2] = {{1, 2}, {3, 4}};

/* check takes the same shapes as an object with automatic storage duration. */
int check(void) {
	struct pair local_pair = {.a[0] = 1, 2};
	int local_matrix[2][2] = {[1][0] = 5, 6};
	struct outer local_outer = {.in.x = 1, 2, 3};
	int local_sized[] = {[2] = 7, 8};
	char local_words[2][4] = {"ab", "cd"};
	int local_plain[2][2] = {{1, 2}, {3, 4}};

	/* The item after the designator fills the rest of the array, not the next
	   member. */
	if (local_pair.a[0] != 1) return 1;
	if (local_pair.a[1] != 2) return 2;
	if (local_pair.b != 0) return 3;

	/* An index designator two levels deep: the item after it goes to the next
	   element of the inner array. */
	if (local_matrix[1][0] != 5) return 4;
	if (local_matrix[1][1] != 6) return 5;
	if (local_matrix[0][0] != 0) return 6;

	/* A designator inside a member, then items that fill the rest of that member
	   and then the member after it. */
	if (local_outer.in.x != 1) return 7;
	if (local_outer.in.y != 2) return 8;
	if (local_outer.z != 3) return 9;

	/* The array of unknown size takes the place the designator named and the one
	   after it. */
	if (sizeof(local_sized) != 4 * sizeof(int)) return 10;
	if (local_sized[2] != 7) return 11;
	if (local_sized[3] != 8) return 12;

	/* Strings in an array of arrays. */
	if (local_words[0][0] != 'a' || local_words[0][1] != 'b') return 13;
	if (local_words[1][0] != 'c' || local_words[1][1] != 'd') return 14;

	/* Braces on every level. */
	if (local_plain[0][0] != 1 || local_plain[0][1] != 2) return 15;
	if (local_plain[1][0] != 3 || local_plain[1][1] != 4) return 16;
	return 0;
}

int main(void) {
	int code = check();
	if (code != 0) return code;

	if (global_pair.a[0] != 1) return 17;
	if (global_pair.a[1] != 2) return 18;
	if (global_pair.b != 0) return 19;
	if (global_matrix[1][0] != 5) return 20;
	if (global_matrix[1][1] != 6) return 21;
	if (global_outer.in.x != 1) return 22;
	if (global_outer.in.y != 2) return 23;
	if (global_outer.z != 3) return 24;
	if (sizeof(global_sized) != 4 * sizeof(int)) return 25;
	if (global_sized[2] != 7) return 26;
	if (global_sized[3] != 8) return 27;
	if (global_words[0][0] != 'a' || global_words[0][1] != 'b') return 28;
	if (global_words[1][0] != 'c' || global_words[1][1] != 'd') return 29;
	if (global_plain[0][0] != 1 || global_plain[0][1] != 2) return 30;
	if (global_plain[1][0] != 3 || global_plain[1][1] != 4) return 31;
	return 0;
}
