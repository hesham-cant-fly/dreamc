// An index that selects a whole row of a two dimensional array stands for a
// pointer to the row's first element, so the value of that index is the address
// of the row and not what is stored at its start (6.3.2.1).

struct table { int pad; int rows[3][2]; };

static struct table one;
static int many[4][3];

int main(void) {
	int *row;
	int (*all)[2] = one.rows;
	one.rows[1][0] = 5;
	one.rows[1][1] = 6;
	row = one.rows[1];
	if (*row != 5) return 1;
	if (row[1] != 6) return 2;
	if (row != one.rows[1]) return 3;
	if (one.rows[1] != all[1]) return 4;
	if (row != all[1]) return 5;
	many[2][1] = 9;
	if (many[2][1] != 9) return 6;
	if (many[2] != &many[2][0]) return 7;
	row = many[2];
	if (row[1] != 9) return 8;
	return 0;
}
