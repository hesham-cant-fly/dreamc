#define V 3
#define W (V + 1)
#if V == 3 && defined(V) && !defined M
one
#elif 1
no
#else
no
#endif
#if 0
no
#elif W == 4
two
#else
no
#endif
#ifdef V
#  ifndef W
no
#  else
three
#  endif
#endif
#if 0
#  if 1
no
#  else
no
#  endif
#else
four
#endif
#if 1
#define INSIDE 1
#endif
INSIDE
#if 0
#define SKIPPED 1
#endif
SKIPPED
