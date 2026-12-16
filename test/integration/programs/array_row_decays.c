// An index that selects a whole row of a two dimensional array stands for a
// pointer to the row's first element, so the value of that index is the address
// of the row and not what is stored at its start (6.3.2.1). The row is checked
// where it can stand: as a function argument, on the right of an assignment, in a
// comparison, as the row of a struct handed back by value, and as a row of a
// three dimensional array.

struct grid { int pad; int rows[3][2]; };
struct holder { char text[2][8]; int cube[2][2][2]; };

static int sum_row(const int *row, int n) {
	int i, total = 0;
	for (i = 0; i < n; i += 1) total += row[i];
	return total;
}

static int sum_flat(const int (*row)[2]) { return row[0][0] + row[0][1] + row[1][0] + row[1][1]; }

static struct grid make(void) {
	struct grid g;
	g.rows[0][0] = 1; g.rows[0][1] = 2;
	g.rows[1][0] = 3; g.rows[1][1] = 4;
	g.rows[2][0] = 5; g.rows[2][1] = 6;
	return g;
}

static struct holder hold(void) {
	struct holder h;
	h.text[0][0] = 'a'; h.text[0][1] = 0;
	h.text[1][0] = 'b'; h.text[1][1] = 0;
	h.cube[1][0][0] = 7; h.cube[1][1][1] = 8;
	return h;
}

int main(void) {
	struct grid g = make();
	struct holder h = hold();
	const int *p;
	char *s;
	int *q;

	if (sum_row(g.rows[1], 2) != 7) return 1;         /* row as a function argument */
	if (sum_flat(g.rows) != 10) return 2;
	if (sum_flat(make().rows) != 10) return 3;         /* row of a struct returned by value */
	p = g.rows[2];
	if (p[0] != 5 || p[1] != 6) return 4;              /* row on the right of an assignment */
	if (g.rows[0] == g.rows[1]) return 5;              /* row in a comparison */
	if (!(g.rows[1] < g.rows[2])) return 6;
	s = h.text[1];
	if (s[0] != 'b') return 7;                         /* row of a char array */
	q = h.cube[1][0];
	if (q[0] != 7) return 8;                           /* a row of a three dimensional array */
	if (h.cube[1][1][1] != 8) return 9;
	if (h.cube[1][1] != &h.cube[1][1][0]) return 10;
	if (*(g.rows[1] + 1) != 4) return 11;
	return 0;
}
