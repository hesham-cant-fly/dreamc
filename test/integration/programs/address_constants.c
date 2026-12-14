/* Address constants: a pointer to an object, to an array and to a string, as the
   initial value of a global variable (6.6). */
int x = 5;
int *p = &x;
int arr[3];
int *q = arr;
char *s = "hello";

int main(void) {
	arr[2] = 3;
	if (*p != 5) return 1;
	if (q[2] != 3) return 2;
	if (s[1] != 'e') return 3;
	*p = 9;
	if (x != 9) return 4;
	return 0;
}
