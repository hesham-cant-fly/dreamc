// A preprocessing number that is not a constant is kept by the lexer, and
// reported where it is read as a constant (6.4.4, 6.4.8).
int a = 08;
int b = 1e;
int c = 12abc;
double d = 1.2.3;
int main(void) { return 0x; }
