struct S { int n; int a[]; };
int main(void) {
	int buf[3] = {2, 7, 8};
	struct S *s = (struct S *)buf;
	if (s->n != 2) return 1;
	if (s->a[0] != 7) return 2;
	if (s->a[1] != 8) return 3;
	return 0;
}
