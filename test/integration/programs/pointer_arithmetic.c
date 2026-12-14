// Pointer arithmetic steps by whole elements, for a pointer, for an array name,
// and with the pointer on either side of the plus (6.5.6).
int arr[4];

int main(void) {
	int *p = &arr[2];
	int *q = arr;
	q = q + 2;
	if (q != p) return 1;
	if (p - 1 != &arr[1]) return 2;
	if (&arr[3] - &arr[1] != 2) return 3;
	if (arr + 3 != &arr[3]) return 4;
	if (2 + arr != &arr[2]) return 5;
	if (1 + 2 != 3) return 6;
	return 0;
}
