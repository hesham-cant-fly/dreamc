#include <stdio.h>

typedef struct Point {
	int x, y;
} Point;

static const char *names[] = {"zero", "one", "two"};

int main(int argc, char **argv) {
	Point p = {.x = 1, .y = 2};
	for (int i = 0; i < argc; i++) {
		if (i % 2 == 0 && argv[i] != NULL) {
			printf("%s %d\n", names[i % 3], p.x + p.y);
		} else {
			p.x <<= 1;
		}
	}
	return 0;
}
