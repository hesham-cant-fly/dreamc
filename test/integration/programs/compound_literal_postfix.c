// A compound literal is a postfix expression, so it may be subscripted, and an
// array compound literal of unknown size takes the size of its initializer
// (6.5.2.5, 6.7.9p22).
struct point { int x, y; };

int main(void) {
	int n = (int[]){8, 9}[0];
	struct point p = (struct point){.x = 1, .y = 2};
	return n + p.x + p.y;
}
