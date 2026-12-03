#define N 10
#define EMPTY
#define PLUS +
#define A B
#define B A + 1
#define foo foo bar
#define int long
int x = N;
EMPTY int y = +PLUS+;
A
B
foo
x N N
#undef N
N
#define N 11 /* redefined after #undef, no warning */
N
