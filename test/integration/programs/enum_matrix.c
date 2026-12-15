/* Enumerations and typedefs end to end: enumerators with explicit values,
   implicit ones that continue from the last, negative ones, duplicates, a value
   an enum used in arithmetic, in a comparison and in a switch, an enum constant
   as an array bound, the size of an enum object, and typedefs of an enum, of a
   struct, of a pointer and of a function pointer, including a typedef name that
   an inner scope declares as an object of its own (6.7.2.2, 6.7.7p2, 6.7.8). */

enum small { zero, one, two, three };

enum given { first = 10, second, third = 3, fourth, fifth = 10, sixth };

enum negative { minus_two = -2, minus_one, plus_one = 1, plus_two };

typedef enum { tea, coffee, water } drink;

typedef struct { int x; int y; } point;

typedef point *point_pointer;

typedef int (*binary)(int, int);

static int add(int a, int b) { return a + b; }
static int mul(int a, int b) { return a * b; }

static long matrix_hash;

static void mix(long value) { matrix_hash = (matrix_hash * 31 + value) & 0xfffffff; }

static long counting(void) {
	long total = 0;
	total += zero + one * 2 + two * 3 + three * 4;
	total += first + second * 2 + third * 3 + fourth * 4 + fifth * 5 + sixth * 6;
	total += minus_two * 7 + minus_one * 8 + plus_one * 9 + plus_two * 10;
	return total;
}

static long arithmetic(void) {
	enum small s = two;
	enum negative n = minus_one;
	long total = s * 10 + n;
	total += (s + 1) * 100;
	total += (n < 0) ? 1000 : 2000;
	total += (s == two) ? 3000 : 4000;
	return total;
}

static long switched(enum small s) {
	switch (s) {
	case zero: return 1;
	case one: return 2;
	case two: return 3;
	case three: return 4;
	}
	return 0;
}

static long sized(void) {
	int cells[three + 2];
	int i = 0;
	while (i < 5) {
		cells[i] = i * i;
		i++;
	}
	return (long)sizeof(enum small) * 1000 + (long)sizeof(enum given) * 100
	     + (long)sizeof(drink) * 10 + cells[4];
}

static long typedefs(void) {
	drink d = coffee;
	point p = {3, 4};
	point_pointer q = &p;
	binary f = add;
	binary g = mul;
	long total = (long)d * 1000;
	total += q->x * 100 + q->y * 10;
	total += f(2, 3) + g(2, 3) * 100;
	/* An inner scope may declare a typedef name as an object of its own
	   (6.7.7p2): "point" names the struct outside and the int inside. */
	{
		int point = 7;
		total += point * 10000;
	}
	total += (long)sizeof(point);
	return total;
}

int main(void) {
	mix(counting());
	mix(arithmetic());
	mix(switched(zero));
	mix(switched(one));
	mix(switched(two));
	mix(switched(three));
	mix(sized());
	mix(typedefs());
	return (int)(matrix_hash % 251);
}
