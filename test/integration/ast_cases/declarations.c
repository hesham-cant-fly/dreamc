typedef unsigned long size_t;
typedef struct Node Node;

struct Node {
	Node *next;
	int value;
	unsigned flags : 4;
	signed int sign : 1;
	char name[16];
	const char *label;
};

union Value {
	int i;
	double d;
	struct { short lo, hi; } parts;
};

enum Color { Red, Green = 2, Blue };

static const char *names[] = {"red", "green", "blue"};
int (*compare)(const void *, const void *);
void (*handlers[4])(int);
extern int global;
register int counter;
const volatile int fixed = 7;
int matrix[3][4];
char *const fixed_pointer = 0;
