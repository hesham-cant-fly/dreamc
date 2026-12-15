/* 6.5 rules, one check each. */
struct pair { int a; int b; };
static int calls;
static int bump(void) { calls += 1; return calls; }
static struct pair make(void) { struct pair p = {3, 4}; return p; }
int main(void) {
	int arr[5] = {10, 20, 30, 40, 50};
	int *p = arr;
	/* 6.5.2.1: a[i] is *(a+i), and i[a] is the same. */
	if (arr[2] != 30) return 1;
	if (2[arr] != 30) return 2;
	if (*(p + 3) != 40) return 3;
	if (p[4] != 50) return 4;
	/* 6.5.2.3: a member of a value, and through a pointer. */
	if (make().b != 4) return 5;
	struct pair v = {7, 8};
	struct pair *q = &v;
	if (q->a != 7 || v.b != 8) return 6;
	/* 6.5.3.2: &*p is p, *&x is x, and sizeof does not run its operand. */
	if (&*p != p) return 7;
	int x = 5;
	if (*&x != 5) return 8;
	calls = 0;
	if (sizeof(bump()) != sizeof(int)) return 9;
	if (calls != 0) return 10;
	/* 6.5.3.1: ! gives 0 or 1, and - on an unsigned wraps. */
	if (!0 != 1 || !5 != 0) return 11;
	unsigned wrap = 0;
	if (-wrap != 0u) return 12;
	/* 6.5.3.3: ++ gives the new value, -- the new value. */
	int i = 4;
	if (++i != 5) return 13;
	if (i++ != 5) return 14;
	if (i != 6) return 15;
	/* 6.5.5: division truncates toward zero, and % takes the sign of the left. */
	if (-7 / 2 != -3) return 16;
	if (-7 % 2 != -1) return 17;
	if (7 % -2 != 1) return 18;
	/* 6.5.6: pointer difference in elements, and int + pointer. */
	if (&arr[4] - &arr[1] != 3) return 19;
	if (*(1 + arr) != 20) return 20;
	/* 6.5.8: an unsigned comparison is made unsigned. */
	if (!(-1 > 0u)) return 21;
	/* 6.5.9: a pointer compares equal to a null pointer constant. */
	int *null = 0;
	if (!(null == 0)) return 22;
	if (null != 0) return 23;
	/* 6.5.11: && and || give 0 or 1 and stop early. */
	calls = 0;
	if ((0 && bump()) != 0) return 24;
	if (calls != 0) return 25;
	if ((1 || bump()) != 1) return 26;
	if (calls != 0) return 27;
	if ((2 && 3) != 1) return 28;
	/* 6.5.12: the conditional operator converts both arms. */
	if ((1 ? 2 : 3u) != 2) return 29;
	if (sizeof(1 ? (char)1 : (char)2) != sizeof(int)) return 30;
	/* 6.5.13: an assignment is a value, and chains right to left. */
	int a2, b2, c2;
	a2 = b2 = c2 = 4;
	if (a2 != 4 || b2 != 4 || c2 != 4) return 31;
	if ((a2 = 9) != 9) return 32;
	/* 6.5.14: the comma gives its right operand, and its type. */
	if ((1, 2) != 2) return 33;
	if (sizeof((char)1, (char)2) != sizeof(char)) return 34;
	/* 6.5.4: a cast to void throws the value away; a pointer cast round trips. */
	bump();
	void *any = (void *)&x;
	if (*(int *)any != 5) return 35;
	(void)bump();
	/* 6.5.10: bitwise on unsigned is the machine's. */
	if ((0xf0u & 0x3cu) != 0x30u) return 36;
	if ((0xf0u | 0x3cu) != 0xfcu) return 37;
	if ((0xf0u ^ 0x3cu) != 0xccu) return 38;
	return 0;
}
