package main

// The headers a freestanding implementation still has to provide (C99 4p6:
// <float.h>, <iso646.h>, <limits.h>, <stdarg.h>, <stdbool.h>, <stddef.h> and
// <stdint.h>; C11 4p6 adds <stdalign.h> and <stdnoreturn.h>). The compiler carries their text, so a program that includes one
// of them compiles with no library on disk, which is what "freestanding" means.
// A file of that name on the search path wins: the compiler's copy is the last
// place an #include looks.

Header :: struct {
	name: string,
	text: string,
}

// The values are the target's: x86-64 Linux, where char is signed, int is 32
// bits, long and pointers are 64, and the byte is 8 bits.
HEADERS :: [?]Header {
	{"stdbool.h", `#ifndef __STDBOOL_H
#define __STDBOOL_H

#define bool _Bool
#define true 1
#define false 0
#define __bool_true_false_are_defined 1

#endif
`},
	{"stdarg.h", `#ifndef __STDARG_H
#define __STDARG_H

/* The System V x86-64 va_list: an array of one struct __va_list_tag, which is
   where the next integer argument and the next floating point argument are in the
   register save area, where the arguments that did not fit in registers begin, and
   that save area itself. The compiler provides the type itself, as the builtin
   __builtin_va_list, so a system header that names the builtin and this header
   agree on one type. */
typedef __builtin_va_list va_list;

#define va_start(ap, last) __builtin_va_start(ap, last)
#define va_arg(ap, type) __builtin_va_arg(ap, type)
#define va_end(ap) __builtin_va_end(ap)
#define va_copy(dest, src) ((dest)[0] = (src)[0])

#endif
`},
	{"float.h", `#ifndef __FLOAT_H
#define __FLOAT_H

/* The target's three floating types are IEEE 754 binary32, binary64 and, for
   long double, the x87 80 bit format. */

#define FLT_RADIX 2
#define FLT_ROUNDS 1
#define FLT_EVAL_METHOD 0

#define FLT_MANT_DIG 24
#define DBL_MANT_DIG 53
#define LDBL_MANT_DIG 64

#define FLT_DIG 6
#define DBL_DIG 15
#define LDBL_DIG 18

#define FLT_MIN_EXP (-125)
#define DBL_MIN_EXP (-1021)
#define LDBL_MIN_EXP (-16381)

#define FLT_MIN_10_EXP (-37)
#define DBL_MIN_10_EXP (-307)
#define LDBL_MIN_10_EXP (-4931)

#define FLT_MAX_EXP 128
#define DBL_MAX_EXP 1024
#define LDBL_MAX_EXP 16384

#define FLT_MAX_10_EXP 38
#define DBL_MAX_10_EXP 308
#define LDBL_MAX_10_EXP 4932

#define FLT_MAX 3.40282346638528859812e+38F
#define DBL_MAX 1.79769313486231570815e+308
/* LDBL_MAX is not here: its value is past the range of a double, and a long
   double constant is read as a double for now (CONFORMANCE.org, Deviations). */

#define FLT_EPSILON 1.19209289550781250000e-7F
#define DBL_EPSILON 2.22044604925031308085e-16
#define LDBL_EPSILON 1.08420217248550443401e-19L

#define FLT_MIN 1.17549435082228750797e-38F
#define DBL_MIN 2.22507385850720138309e-308
/* LDBL_MIN and LDBL_TRUE_MIN are not here either, for the same reason. */

#define FLT_TRUE_MIN 1.40129846432481707092e-45F
#define DBL_TRUE_MIN 4.94065645841246544177e-324

#define FLT_DECIMAL_DIG 9
#define DBL_DECIMAL_DIG 17
#define LDBL_DECIMAL_DIG 21

#endif
`},
	{"iso646.h", `#ifndef __ISO646_H
#define __ISO646_H

#define and &&
#define and_eq &=
#define bitand &
#define bitor |
#define compl ~
#define not !
#define not_eq !=
#define or ||
#define or_eq |=
#define xor ^
#define xor_eq ^=

#endif
`},
	{"stdalign.h", `#ifndef __STDALIGN_H
#define __STDALIGN_H

#define alignas _Alignas
#define alignof _Alignof
#define __alignas_is_defined 1
#define __alignof_is_defined 1

#endif
`},
	{"stdnoreturn.h", `#ifndef __STDNORETURN_H
#define __STDNORETURN_H

#define noreturn _Noreturn
#define __noreturn_is_defined 1

#endif
`},
	{"stddef.h", `#ifndef __STDDEF_H
#define __STDDEF_H

typedef unsigned long size_t;
typedef long ptrdiff_t;
typedef int wchar_t;

// The type with the strictest alignment of any: a long long and a long double,
// which on this target is the widest thing the stack holds (7.19p3).
typedef struct {
	long long __max_align_ll;
	long double __max_align_ld;
} max_align_t;

#define NULL ((void *)0)
// offsetof is the builtin: the compiler knows the layout, so the member is not
// reached through a null pointer at all (7.17).
#define offsetof(type, member) __builtin_offsetof(type, member)

#endif
`},
	{"complex.h", `#ifndef __COMPLEX_H
#define __COMPLEX_H

#define complex _Complex
#define imaginary _Imaginary

// A complex value is two reals side by side (6.2.5p13), so a complex value is
// built from two of them by writing them into a union that also names the complex
// value they make (6.5.2.3p3).
static double _Complex __complex_double_from(double re, double im) {
	union { double parts[2]; double _Complex value; } u;
	u.parts[0] = re;
	u.parts[1] = im;
	return u.value;
}

static float _Complex __complex_float_from(float re, float im) {
	union { float parts[2]; float _Complex value; } u;
	u.parts[0] = re;
	u.parts[1] = im;
	return u.value;
}

static long double _Complex __complex_long_double_from(long double re, long double im) {
	union { long double parts[2]; long double _Complex value; } u;
	u.parts[0] = re;
	u.parts[1] = im;
	return u.value;
}

#define CMPLX(x, y) __complex_double_from((double)(x), (double)(y))
#define CMPLXF(x, y) __complex_float_from((float)(x), (float)(y))
#define CMPLXL(x, y) __complex_long_double_from((long double)(x), (long double)(y))

#define _Complex_I CMPLXF(0.0f, 1.0f)
#define I _Complex_I

#define __STDC_VERSION_COMPLEX_H__ 201112L

#endif
`},
	{"stdint.h", `#ifndef __STDINT_H
#define __STDINT_H

typedef signed char int8_t;
typedef short int16_t;
typedef int int32_t;
typedef long int64_t;

typedef unsigned char uint8_t;
typedef unsigned short uint16_t;
typedef unsigned int uint32_t;
typedef unsigned long uint64_t;

typedef signed char int_least8_t;
typedef short int_least16_t;
typedef int int_least32_t;
typedef long int_least64_t;

typedef unsigned char uint_least8_t;
typedef unsigned short uint_least16_t;
typedef unsigned int uint_least32_t;
typedef unsigned long uint_least64_t;

typedef signed char int_fast8_t;
typedef long int_fast16_t;
typedef long int_fast32_t;
typedef long int_fast64_t;

typedef unsigned char uint_fast8_t;
typedef unsigned long uint_fast16_t;
typedef unsigned long uint_fast32_t;
typedef unsigned long uint_fast64_t;

typedef long intptr_t;
typedef unsigned long uintptr_t;
typedef long intmax_t;
typedef unsigned long uintmax_t;

#define INT8_MIN (-128)
#define INT8_MAX 127
#define UINT8_MAX 255
#define INT16_MIN (-32768)
#define INT16_MAX 32767
#define UINT16_MAX 65535
#define INT32_MIN (-2147483647 - 1)
#define INT32_MAX 2147483647
#define UINT32_MAX 4294967295U
#define INT64_MIN (-9223372036854775807L - 1L)
#define INT64_MAX 9223372036854775807L
#define UINT64_MAX 18446744073709551615UL

#define INT_LEAST8_MIN INT8_MIN
#define INT_LEAST8_MAX INT8_MAX
#define UINT_LEAST8_MAX UINT8_MAX
#define INT_LEAST16_MIN INT16_MIN
#define INT_LEAST16_MAX INT16_MAX
#define UINT_LEAST16_MAX UINT16_MAX
#define INT_LEAST32_MIN INT32_MIN
#define INT_LEAST32_MAX INT32_MAX
#define UINT_LEAST32_MAX UINT32_MAX
#define INT_LEAST64_MIN INT64_MIN
#define INT_LEAST64_MAX INT64_MAX
#define UINT_LEAST64_MAX UINT64_MAX

#define INT_FAST8_MIN INT8_MIN
#define INT_FAST8_MAX INT8_MAX
#define UINT_FAST8_MAX UINT8_MAX
#define INT_FAST16_MIN INT64_MIN
#define INT_FAST16_MAX INT64_MAX
#define UINT_FAST16_MAX UINT64_MAX
#define INT_FAST32_MIN INT64_MIN
#define INT_FAST32_MAX INT64_MAX
#define UINT_FAST32_MAX UINT64_MAX
#define INT_FAST64_MIN INT64_MIN
#define INT_FAST64_MAX INT64_MAX
#define UINT_FAST64_MAX UINT64_MAX

#define INTPTR_MIN INT64_MIN
#define INTPTR_MAX INT64_MAX
#define UINTPTR_MAX UINT64_MAX
#define INTMAX_MIN INT64_MIN
#define INTMAX_MAX INT64_MAX
#define UINTMAX_MAX UINT64_MAX

#define PTRDIFF_MIN INT64_MIN
#define PTRDIFF_MAX INT64_MAX
#define SIG_ATOMIC_MIN INT32_MIN
#define SIG_ATOMIC_MAX INT32_MAX
#define SIZE_MAX UINT64_MAX
#define WCHAR_MIN INT32_MIN
#define WCHAR_MAX INT32_MAX
#define WINT_MIN 0U
#define WINT_MAX UINT32_MAX

#define INT8_C(c) c
#define INT16_C(c) c
#define INT32_C(c) c
#define INT64_C(c) c ## L
#define UINT8_C(c) c
#define UINT16_C(c) c
#define UINT32_C(c) c ## U
#define UINT64_C(c) c ## UL
#define INTMAX_C(c) c ## L
#define UINTMAX_C(c) c ## UL

#endif
`},
	{"limits.h", `#ifndef __LIMITS_H
#define __LIMITS_H

#define CHAR_BIT 8

#define SCHAR_MIN (-128)
#define SCHAR_MAX 127
#define UCHAR_MAX 255

#define CHAR_MIN SCHAR_MIN
#define CHAR_MAX SCHAR_MAX

#define SHRT_MIN (-32768)
#define SHRT_MAX 32767
#define USHRT_MAX 65535

#define INT_MIN (-2147483647 - 1)
#define INT_MAX 2147483647
#define UINT_MAX 4294967295U

#define LONG_MIN (-9223372036854775807L - 1L)
#define LONG_MAX 9223372036854775807L
#define ULONG_MAX 18446744073709551615UL

#define LLONG_MIN (-9223372036854775807LL - 1LL)
#define LLONG_MAX 9223372036854775807LL
#define ULLONG_MAX 18446744073709551615ULL

#define MB_LEN_MAX 1

#endif
`},
}

// builtin_header is the text of one of the headers the compiler carries.
builtin_header :: proc(name: string) -> (text: string, ok: bool) {
	for header in HEADERS {
		if header.name == name {
			return header.text, true
		}
	}
	return "", false
}
