/* A parameter whose type is a pointer to a variable length array, "int
   grid[rows][cols]": the bound of each inner array names an earlier parameter,
   which the body declares in its own scope, and the stride between rows is a
   value worked out while the function runs (6.7.5.2, 6.7.6.2p6, 6.7.6.3p15). An
   array with a fixed bound is compatible with one whose bound is not a constant
   expression, so a plain two dimensional array can be passed to it. */
int sum(int rows, int cols, int grid[rows][cols]) {
	int total = 0;
	int r = 0;
	while (r < rows) {
		int c = 0;
		while (c < cols) {
			total += grid[r][c];
			c++;
		}
		r++;
	}
	return total;
}

int cell(int a, int b, int c, int cube[a][b][c], int i, int j, int k) {
	return cube[i][j][k];
}

int sum_pointer(int rows, int cols, int (*grid)[cols]) {
	return sum(rows, cols, grid);
}

/* A variable length array of the caller's own, handed on to the callee. */
int filled(int rows, int cols) {
	int grid[rows][cols];
	int r = 0;
	while (r < rows) {
		int c = 0;
		while (c < cols) {
			grid[r][c] = r * 10 + c;
			c++;
		}
		r++;
	}
	return sum(rows, cols, grid);
}

/* A parameter of a parameter list, named by the bound of a later one. */
int first_row(int rows, int cols, int grid[rows][cols]) {
	return grid[0][cols - 1] + rows;
}

int main(void) {
	int flat[2][3] = {{1, 2, 3}, {4, 5, 6}};
	int cube[2][2][3] = {{{1, 2, 3}, {4, 5, 6}}, {{7, 8, 9}, {10, 11, 12}}};

	if (sum(2, 3, flat) != 21) return 1;
	if (sum_pointer(2, 3, flat) != 21) return 2;

	/* A sub-array of a three dimensional array is a pointer to its first row. */
	if (sum(2, 3, cube[0]) != 21) return 3;
	if (sum(2, 3, cube[1]) != 57) return 4;

	if (cell(2, 2, 3, cube, 1, 1, 2) != 12) return 5;
	if (cell(2, 2, 3, cube, 0, 1, 0) != 4) return 6;

	if (filled(3, 4) != 138) return 7;
	if (first_row(2, 3, flat) != 5) return 8;
	return 0;
}
