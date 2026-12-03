#if (1 ? 2 : 3) == 2 && 1u - 2 > 0
unsigned_wraps
#endif
#if -1 < 0 && !(-1 < 0u)
signed_vs_unsigned
#endif
#if 1 << 4 == 16 && -8 >> 1 == -4 && ~0 == -1
shifts
#endif
#if 0 && 1/0
no
#else
short_circuit
#endif
#if 'a' == 97 && 0x10 == 16 && 010 == 8
constants
#endif
#if UNDEFINED || int
no
#else
identifiers_are_zero
#endif
