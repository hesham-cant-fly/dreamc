// The bit builtins swap and count the bits of a word, and the machine has an
// instruction for each of them (7.1.4p1). The count of the bits of a zero is
// undefined for clz and ctz, so every value here is one whose answer is defined.

int main(void) {
	int total = 0;
	total += __builtin_bswap16(0x1234) == 0x3412 ? 1 : 0;
	total += __builtin_bswap32(0x12345678u) == 0x78563412u ? 2 : 0;
	total += __builtin_bswap64(0x0102030405060708ull) == 0x0807060504030201ull ? 4 : 0;
	total += __builtin_clz(1u) == 31 ? 8 : 0;
	total += __builtin_clzll(1ull) == 63 ? 16 : 0;
	total += __builtin_ctz(8u) == 3 ? 32 : 0;
	total += __builtin_ctzll(0x100000000ull) == 32 ? 64 : 0;
	total += __builtin_ffs(0) == 0 ? 128 : 0;
	return total;
}
