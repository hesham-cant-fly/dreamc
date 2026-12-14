/* Old style (K&R) function definitions: the parameter types come from the
   declarations between the parameter list and the body, and a parameter with no
   declaration is an int (6.9.1). */
int add(a, b)
int a;
int b;
{
	return a + b;
}

int twice(x)
{
	return x + x;
}

long scale(value, factor)
long value;
int factor;
{
	return value * factor;
}

int main(void) {
	if (add(2, 3) != 5) return 1;
	if (twice(4) != 8) return 2;
	if (scale(3L, 4) != 12L) return 3;
	return 0;
}
