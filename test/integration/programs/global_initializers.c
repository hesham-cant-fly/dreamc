/* Braced initializers of global objects: an array, a struct and an array of
   arrays, written out in .data byte for byte (6.7.8). */
struct point { int x; int y; };
int a[3] = {1, 2, 3};
struct point p = {4, 5};
int m[2][2] = { {1, 2}, {3, 4} };
int main(void) {
	if (a[0] != 1 || a[2] != 3) return 1;
	if (p.x != 4 || p.y != 5) return 2;
	if (m[1][0] != 3 || m[1][1] != 4) return 3;
	return 0;
}
