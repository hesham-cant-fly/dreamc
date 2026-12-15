struct pair { int a; int b; };
static int twice(int n) { return n * 2; }
static struct pair pick(int n) { struct pair p; p.a = n; p.b = n + 1; return p; }
int main(void) {
	int arr[4] = {1, 2, 3, 4};
	int *p = arr;
	/* &arr is the address of the whole array, so stepping it steps 16 bytes. */
	if ((char *)(&arr + 1) - (char *)&arr != 16) return 1;
	if (sizeof(&arr) != sizeof(int *)) return 2;
	/* A function name is a pointer, and *f is the same function. */
	int (*f)(int) = twice;
	if (f(3) != 6) return 3;
	if ((*f)(3) != 6) return 4;
	if ((&twice)(4) != 8) return 5;
	if (f != twice) return 6;
	/* A conditional over two values of one struct type is a value of it. */
	struct pair r = pick(1) .a > 0 ? pick(2) : pick(3);
	if (r.a != 2 || r.b != 3) return 7;
	/* A conditional with a null pointer constant keeps the pointer type. */
	int *q = p ? p : 0;
	if (q != p) return 8;
	if (sizeof(p ? p : 0) != sizeof(int *)) return 9;
	/* A comma in a for step, and a conditional as a loop bound. */
	int i, j;
	for (i = 0, j = 10; i < (j > 5 ? 3 : 1); i++, j--) ;
	if (i != 3) return 10;
	if (j != 7) return 11;
	/* ++ on a pointer steps by the element. */
	int *step = arr;
	step++;
	if (*step != 2) return 12;
	--step;
	if (*step != 1) return 13;
	/* A cast to a narrow type keeps the low bits, signed or not. */
	if ((char)-1 != -1) return 14;
	if ((unsigned char)-1 != 255) return 15;
	if ((unsigned short)0x12345 != 0x2345) return 16;
	/* Compound assignment through a pointer, and its value. */
	int *at = &arr[1];
	if ((*at += 5) != 7) return 17;
	if (arr[1] != 7) return 18;
	/* && with pointers, and || with a pointer. */
	if (!(p && 1)) return 19;
	if ((int *)0 || 0) return 20;
	/* A conditional with both arms void is void. */
	int seen = 0;
	1 ? (void)(seen = 1) : (void)0;
	if (seen != 1) return 21;
	return 0;
}
