// A struct, a member through a pointer, and a struct initializer.
struct Point {
	int x;
	int y;
};

int total(struct Point *point) {
	return point->x + point->y;
}

int main(void) {
	struct Point p = {.x = 3, .y = 4};
	struct Point q;
	q.x = 10;
	q.y = 20;
	return total(&p) + total(&q);
}
