/* Reaching the } that ends main returns 0, whatever the last statement left
   behind (5.1.2.2.3). The x86 backend used to hand back %rax as it stood. */
struct point {
	int x;
	int y;
	long tag;
};

int main(void) {
	struct point p;
	int i;

	p.x = 41;
	p.y = 1;
	for (i = 0; i < 8; i++) {
		p.tag = i * 7;
	}
}
