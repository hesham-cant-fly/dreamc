/* Compound literals: an object with no name, whose address is its value
   (6.5.2.5). */
struct point { int x; int y; };
int sum(struct point p) { return p.x + p.y; }
int main(void) {
	if (sum((struct point){3, 4}) != 7) return 1;
	struct point *p = &(struct point){5, 6};
	if (p->x != 5 || p->y != 6) return 2;
	int n = (int){9};
	if (n != 9) return 3;
	return 0;
}
