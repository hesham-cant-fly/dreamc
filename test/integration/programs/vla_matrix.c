/* A variable length array of more than one dimension: the size of the whole
   object, the size of a row, and an element reached through a stride that is a
   value worked out from the bounds the declaration gave (6.5.3.4, 6.7.5.2). */
int main(void) {
	int rows = 3;
	int cols = 4;
	int grid[rows][cols];
	int i, j;
	for (i = 0; i < rows; i++) {
		for (j = 0; j < cols; j++) {
			grid[i][j] = i * 10 + j;
		}
	}
	if (sizeof grid != 3 * 4 * 4) return 1;
	if (sizeof grid[0] != 16) return 2;
	if (grid[0][0] != 0) return 3;
	if (grid[2][3] != 23) return 4;
	if (grid[1][0] != 10) return 5;
	if (grid[0][3] != 3) return 6;
	{
		/* A row taken as an object of its own, and the element after it. */
		int (*row)[4] = (int (*)[4])grid;
		if (sizeof *row != 16) return 7;
		if ((*row)[1] != 1) return 8;
		if (row[2][1] != 21) return 9;
	}
	{
		/* Two arrays whose bounds are different values of the same names. */
		int n = 2;
		int wide[n][n + 1];
		wide[1][2] = 7;
		if (sizeof wide != 2 * 3 * 4) return 10;
		if (wide[1][2] != 7) return 11;
	}
	return 0;
}
