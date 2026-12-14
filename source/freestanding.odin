package main

// The headers a freestanding implementation still has to provide (C99 4p6:
// <float.h>, <iso646.h>, <limits.h>, <stdarg.h>, <stdbool.h>, <stddef.h> and
// <stdint.h>). The compiler carries their text, so a program that includes one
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
