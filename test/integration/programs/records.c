struct P { int x; int y; };
int main(void) { struct P a; a.x = 3; a.y = 4; struct P b; b = a; b.x = b.x + 1; return b.x + b.y; }
