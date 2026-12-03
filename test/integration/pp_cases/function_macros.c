#define SUM(a, b) ((a) + (b))
#define STR(x) #x
#define XSTR(x) STR(x)
#define CAT(a, b) a ## b
#define N 3
#define F(x) x + G
#define G(x) x * 2
#define LOG(fmt, ...) printf(fmt __VA_OPT__(,) __VA_ARGS__)
#define ID(x) x
SUM(1, SUM(2, N))
STR(a  +   "q\n")  XSTR(N)
CAT(x, 1) CAT(, y) CAT(1, 2)
F(1)(2)
LOG("a") LOG("a", 1, 2)
ID(ID)(5)
  SUM(1,
      2) tail
