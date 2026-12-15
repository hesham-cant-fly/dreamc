// Objects with static storage duration that start with the address of another
// object, or with one stepped along it by an integer constant expression: an
// address constant is a pointer to an object plus or minus an integer constant
// (6.6p9). Each value is read back through the pointer to show it names the
// object it should.

int values[5] = {10, 20, 30, 40, 50};
struct pair { int a; int b; } made = {7, 8};
static int *third = &values[2];
static int *second = values + 1;
static int *last = values + 4;
static int *back = &values[4] - 3;
static char *middle = "hello" + 2;
static int *member = &made.b;
static int *null_plain = 0;
static void *null_void = (void *)0;
static int *null_cast = (int *)0;

int main(void) {
	if (*third != 30) return 1;
	if (*second != 20) return 2;
	if (*last != 50) return 3;
	if (*back != 20) return 4;
	if (*middle != 'l') return 5;
	if (*member != 8) return 6;
	if (null_plain != 0 || null_void != 0 || null_cast != 0) return 7;
	values[2] = 31;
	if (*third != 31) return 8;
	made.b = 9;
	if (*member != 9) return 9;
	values[4] = 51;
	if (*last != 51) return 10;
	return 0;
}
