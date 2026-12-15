// Rules from 6.5 that are easy to get wrong: a pointer difference is a count of
// elements and not of bytes (6.5.6p9), a null pointer constant beside a pointer
// gives the pointer type (6.5.15p6), a floating constant may be the operand of a
// cast in an integer constant expression (6.6p6), and a function declared inside a
// block is a declaration and not an object (6.2.2p4).
enum { A = (int)3.9, B = (int)-3.9, C = 2 + 3 * 4 };

int local(int x) { return x - 2; }

struct pair { int a, b; };

int main(void) {
	int arr[4] = {10, 20, 30, 40};
	int *p = arr + 2;
	if (p - arr != 2) return 1;
	if (arr + 3 - arr != 3) return 2;
	if (p - (arr + 3) != -1) return 3;
	char text[8];
	char *q = text + 5;
	if (q - text != 5) return 4;
	double values[4];
	double *r = values + 3;
	if (r - values != 3) return 5;
	int flag = 1;
	int *chosen = flag ? &arr[1] : 0;
	if (chosen != &arr[1]) return 6;
	chosen = flag ? 0 : &arr[1];
	if (chosen != 0) return 7;
	if (A != 3) return 8;
	if (B != -3) return 9;
	if (C != 14) return 10;
	// A function declared inside a block is only a declaration (6.2.2p4), and
	// sizeof of a function is not allowed at all (6.5.3.4p1).
	int local(int);
	if (local(2) != 0) return 11;
	// A conditional whose sides are structs is a struct, and only the chosen side is
	// evaluated (6.5.15).
	struct pair one = {1, 2};
	struct pair two = {3, 4};
	int pick = 0;
	struct pair chosen_pair = pick ? one : two;
	if (chosen_pair.a != 3 || chosen_pair.b != 4) return 12;
	pick = 1;
	struct pair other = pick ? one : two;
	if (other.a != 1 || other.b != 2) return 13;
	int *side = pick ? 0 : &one.a;
	if (side != 0) return 14;
	side = pick ? &one.a : 0;
	if (side != &one.a) return 15;
	// ++ and -- on a floating point object step by one of its kind, not by one of
	// the bits (6.5.2.4).
	double d = 2.5;
	d++;
	if (d != 3.5) return 16;
	--d;
	if (d != 2.5) return 17;
	double old = d++;
	if (old != 2.5 || d != 3.5) return 18;
	// A pointer steps back by whole elements too.
	int *back = &arr[1];
	back--;
	if (back != arr) return 19;
	// An array is not read out of a pointer: it is the address of its first element
	// (6.3.2.1).
	int grid[2][3] = {{1, 2, 3}, {4, 5, 6}};
	if (*(*(grid + 1) + 1) != 5) return 20;
	int i = 0, j = 10;
	for (i = 0, j = 10; i < 3; i++, j--) {
		;
	}
	if (i != 3 || j != 7) return 21;
	return 0;
}
