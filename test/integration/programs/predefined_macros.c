// The macros an implementation predefines for x86-64 Linux (6.10.8): the widths, the
// limits and the type names a libc header builds its own typedefs from. Each one is
// checked against the type it names, so a macro that disagrees with the compiler's
// own answer is caught here rather than inside a header.
#if __CHAR_BIT__ != 8
#error __CHAR_BIT__
#endif
#if __SIZEOF_SHORT__ != 2 || __SIZEOF_INT__ != 4 || __SIZEOF_LONG__ != 8
#error integer widths
#endif
#if __SIZEOF_LONG_LONG__ != 8 || __SIZEOF_POINTER__ != 8 || __SIZEOF_SIZE_T__ != 8
#error more widths
#endif
#if __SIZEOF_FLOAT__ != 4 || __SIZEOF_DOUBLE__ != 8 || __SIZEOF_LONG_DOUBLE__ != 16
#error floating widths
#endif
#if __SIZEOF_WCHAR_T__ != 4 || __SIZEOF_WINT_T__ != 4 || __SIZEOF_PTRDIFF_T__ != 8
#error wide widths
#endif
#if __SCHAR_MAX__ != 127 || __SHRT_MAX__ != 32767
#error small limits
#endif
#if __INT_MAX__ != 2147483647
#error int limit
#endif
#if __LONG_MAX__ != 9223372036854775807L || __LONG_LONG_MAX__ != 9223372036854775807LL
#error long limits
#endif
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error byte order
#endif
#if __ORDER_LITTLE_ENDIAN__ != 1234 || __ORDER_BIG_ENDIAN__ != 4321 || __ORDER_PDP_ENDIAN__ != 3412
#error order values
#endif
#if !defined(__LP64__) || !defined(_LP64) || !defined(__x86_64__) || !defined(__linux__)
#error target
#endif
#if !defined(__ELF__) || !defined(__unix__)
#error object format
#endif
#if __FLT_EVAL_METHOD__ != 0 || __FLT_RADIX__ != 2
#error floating point model
#endif

// A type name macro has to name a type of the width the matching macro reports.
static int checks(void) {
	return (int)(sizeof(__SIZE_TYPE__) - __SIZEOF_SIZE_T__) +
	       (int)(sizeof(__PTRDIFF_TYPE__) - __SIZEOF_PTRDIFF_T__) +
	       (int)(sizeof(__WCHAR_TYPE__) - __SIZEOF_WCHAR_T__) +
	       (int)(sizeof(__WINT_TYPE__) - __SIZEOF_WINT_T__) +
	       (int)(sizeof(__INTPTR_TYPE__) - __SIZEOF_POINTER__) +
	       (int)(sizeof(__UINTPTR_TYPE__) - __SIZEOF_POINTER__) +
	       (int)(sizeof(__INT8_TYPE__) - 1) +
	       (int)(sizeof(__INT16_TYPE__) - 2) +
	       (int)(sizeof(__INT32_TYPE__) - 4) +
	       (int)(sizeof(__INT64_TYPE__) - 8) +
	       (int)(sizeof(__UINT8_TYPE__) - 1) +
	       (int)(sizeof(__UINT16_TYPE__) - 2) +
	       (int)(sizeof(__UINT32_TYPE__) - 4) +
	       (int)(sizeof(__UINT64_TYPE__) - 8);
}

// The limits a header may compare against have to be the type's own limits.
static int limits(void) {
	if ((__INT8_TYPE__)__INT8_MAX__ != 127) return 1;
	if ((__INT64_TYPE__)__INT64_MAX__ < 0) return 2;
	if ((__UINT64_TYPE__)__UINT64_MAX__ + 1 != 0) return 3;
	if ((__SIZE_TYPE__)__SIZE_MAX__ + 1 != 0) return 4;
	return 0;
}

int main(void) {
	if (checks() != 0) return 1;
	return limits();
}
