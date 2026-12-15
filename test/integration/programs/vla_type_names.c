// sizeof and _Alignof take a type name, and a variable length array named there
// has its size worked out from bounds that name objects inside the function, so
// the name is checked where it stands and the size is a value (6.5.3.4).
int main(void) {
	int n = 3;
	if (sizeof(int[n]) != 12) return 1;
	if (sizeof(char[n * 2]) != 6) return 2;
	if (sizeof(int[n][n]) != 36) return 3;
	int a[n];
	if (sizeof a != 12) return 4;
	if (_Alignof(int[n]) != 4) return 5;
	{
		int m = 5;
		if (sizeof(int[m]) != 20) return 6;
		if (sizeof(short[m + 1]) != 12) return 7;
	}
	return 0;
}
