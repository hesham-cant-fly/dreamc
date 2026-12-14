// An old style definition whose parameter is declared narrower than the type its
// argument arrives as: the value is converted on entry (6.5.2.2). An extern
// declaration with an initializer is a definition, so it is written here (6.9.2p2).
extern int base = 4;

int take(c, d)
char c;
double d;
{
	return c + (int)d;
}

int plain(a) {
	return a;
}

int main(void) {
	return take(3, 2.5) + plain(2) + base;
}
