// The body of musl 1.2.6's __islessf, taken from its math.h after preprocessing,
// with a stub for __fpclassifyl so that the program links. It is here because it
// crashed the compiler: a conditional whose branches are sizeof comparisons, inside
// a function whose arguments need the conversion a call puts around them, reached a
// cast node that has no type name of its own and the checker read past the table.
typedef float float_t;
typedef double double_t;

static int __fpclassifyl(long double value) {
	if (value == 0.0L) return 2;
	if (value != value) return 0;
	return 1;
}

static inline unsigned __FLOAT_BITS(float __f) {
	union {
		float __f;
		unsigned __i;
	} __u;
	__u.__f = __f;
	return __u.__i;
}

static inline unsigned long long __DOUBLE_BITS(double __f) {
	union {
		double __f;
		unsigned long long __i;
	} __u;
	__u.__f = __f;
	return __u.__i;
}

static inline int __islessf(float_t __x, float_t __y) {
	return !((sizeof((__x)) == sizeof(float) ? (__FLOAT_BITS((__x)) & 0x7fffffff) > 0x7f800000 : sizeof((__x)) == sizeof(double) ? (__DOUBLE_BITS((__x)) & -1ULL >> 1) > 0x7ffULL << 52 : __fpclassifyl((__x)) == 0) ? ((void)(__y), 1) : (sizeof((__y)) == sizeof(float) ? (__FLOAT_BITS((__y)) & 0x7fffffff) > 0x7f800000 : sizeof((__y)) == sizeof(double) ? (__DOUBLE_BITS((__y)) & -1ULL >> 1) > 0x7ffULL << 52 : __fpclassifyl((__y)) == 0)) && __x < __y;
}

int main(void) {
	if (!__islessf(1.0f, 2.0f)) return 1;
	if (__islessf(2.0f, 1.0f)) return 2;
	if (__islessf(2.0f, 2.0f)) return 3;
	return 0;
}
