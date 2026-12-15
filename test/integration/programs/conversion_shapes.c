/* The values of the shapes the constraints allow (6.5.15, 6.5.16, 6.5.2.2). */
struct one { int a; int b; };
static int take(struct one v) { return v.a * 10 + v.b; }
static struct one make(int a, int b) { struct one v; v.a = a; v.b = b; return v; }
static int unprototyped();
static int add_two(int a, int b) { return a + b; }
static int unprototyped() { return 0; }
int main(void) {
	int x = 5;
	/* A conditional over two pointers to different object types is a void
	   pointer, and it compares with both of them. */
	int *ip = &x;
	double *dp = 0;
	void *v = 1 ? ip : dp;
	if (v != ip) return 1;
	if (sizeof(1 ? ip : dp) != sizeof(void *)) return 2;
	/* A struct goes to a function and comes back by value. */
	if (take(make(2, 3)) != 23) return 3;
	/* An unprototyped function is called with the arguments it was declared
	   without, and the call is made as the definition says (6.5.2.2p6). */
	if (unprototyped() != 0) return 4;
	if (add_two(2, 3) != 5) return 5;
	/* The conditional of two values of one struct type is that struct. */
	struct one p = {1, 2}, q = {3, 4};
	struct one r = x > 0 ? p : q;
	if (r.a != 1 || r.b != 2) return 6;
	/* A pointer to void takes an object pointer and gives it back. */
	void *any = ip;
	if (*(int *)any != 5) return 7;
	return 0;
}
