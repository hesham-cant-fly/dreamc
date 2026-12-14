struct pair {
	int a;
	int b;
};

_Thread_local int values[3] = {1, 2, 3};
_Thread_local struct pair p = {4, 5};
_Thread_local long big = 12;

int main(void) {
	if (values[0] != 1) return 1;
	if (values[2] != 3) return 2;
	if (p.a != 4) return 3;
	if (p.b != 5) return 4;
	if (big != 12) return 7;
	values[1] += 10;
	if (values[1] != 12) return 8;
	return 0;
}
