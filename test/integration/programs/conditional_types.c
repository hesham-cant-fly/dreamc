/* 6.5 type rules: what the conditional operator, the conversions and the
   comparisons make of their operands. */
struct one { int a; };
struct two { int a; };
int main(void) {
	int i = 5;
	unsigned u = 7;
	char c = 1;
	short s = 2;
	const int *cp = &i;
	/* 6.5.15: two arithmetic operands are converted to a common type. */
	if (sizeof(1 ? 1 : 2u) != sizeof(unsigned)) return 1;
	if (sizeof(1 ? (char)1 : 2) != sizeof(int)) return 2;
	if (sizeof(1 ? (short)1 : (short)2) != sizeof(int)) return 3;
	if (sizeof(1 ? 1.0 : 1) != sizeof(double)) return 4;
	if (sizeof(1 ? 1.0f : 1.0) != sizeof(double)) return 5;
	/* A pointer and a null pointer constant give the pointer type. */
	if (sizeof(1 ? (int *)0 : 0) != sizeof(int *)) return 6;
	/* A void pointer and an object pointer give a void pointer. */
	if (sizeof(1 ? (void *)0 : &i) != sizeof(void *)) return 7;
	/* Two pointers to compatible types give that pointer type. */
	if (sizeof(1 ? &i : &i) != sizeof(int *)) return 8;
	/* Two operands of the same struct type give that struct type. */
	if (sizeof(1 ? (struct one){1} : (struct one){2}) != sizeof(struct one)) return 9;
	/* 6.3.1.2: a scalar assigned to _Bool becomes 0 or 1. */
	_Bool b = 0.5;
	if (b != 1) return 10;
	b = 0;
	if (b != 0) return 11;
	b = (void *)&i != 0;
	if (b != 1) return 12;
	/* 6.3.1.3 and 6.3.1.4: an assignment converts to the type of the object. */
	int truncated = 3.9;
	if (truncated != 3) return 13;
	unsigned wrapped = -1;
	if (wrapped != 4294967295u) return 14;
	char narrowed = 300;
	if (narrowed != 44) return 15;
	/* A qualified pointer takes an unqualified one, not the other way. */
	if (*cp != 5) return 16;
	/* 6.5.8 and 6.5.9: pointers to compatible types compare, and a pointer
	   compares with a void pointer. */
	int *p = &i;
	void *v = p;
	if (!(p == v)) return 17;
	if (p != &i) return 18;
	/* 6.5.2.2: a function designator used as a value is a pointer to it. */
	if (sizeof(&main) != sizeof(void (*)(void))) return 19;
	/* 6.5.4: an integer may be cast to a pointer and back. */
	int *round = (int *)(unsigned long)&i;
	if (*round != 5) return 20;
	/* 6.5.3.2: & of an array is a pointer to the array. */
	int arr[4];
	if (sizeof(&arr) != sizeof(int (*)[4])) return 21;
	/* 6.5.9: a null pointer constant compares with a pointer of any type. */
	struct one *op = 0;
	if (op != 0) return 22;
	if (1 ? (struct one *)0 : 0) return 23;
	(void)u; (void)c; (void)s;
	return 0;
}
