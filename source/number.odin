package main

import "core:fmt"

// Numeric constants (ISO/IEC 9899:2011 6.4.4.1 and 6.4.4.2). The lexer scans a
// "preprocessing number" (6.4.8), which is any run of digits, letters, dots and
// signs after e/E/p/P, and number_parse then checks that it is a valid integer
// or floating constant and works out its base, suffix and value.

NumberKind :: enum {
	Integer,
	Float,
}

Number :: struct {
	kind:         NumberKind,
	base:         IntBase, // integers only
	int_suffix:   IntSuffix, // integers only
	float_suffix: FloatSuffix, // floats only
	value:        u64, // integers only
}

// NumberError says what is wrong with a number and where, as a byte range
// relative to the start of its text. The message is allocated with the temp
// allocator.
NumberError :: struct {
	message: string,
	offset:  int,
	length:  int,
}

number_parse :: proc(text: string) -> (number: Number, error: Maybe(NumberError)) {
	fail :: proc(offset, length: int, format: string, args: ..any) -> Maybe(NumberError) {
		return NumberError{message = fmt.tprintf(format, ..args), offset = offset, length = length}
	}

	i := 0
	is_hex := len(text) > 1 && text[0] == '0' && (text[1] == 'x' || text[1] == 'X')
	if is_hex {
		i = 2
	}
	digits_start := i
	digits := 0
	is_float := false
	point := -1

	// Mantissa: digits with at most one point.
	for i < len(text) {
		c := text[i]
		if is_hex ? is_hex_digit(c) : (c >= '0' && c <= '9') {
			digits += 1
		} else if c == '.' && point < 0 {
			point = i
			is_float = true
		} else {
			break
		}
		i += 1
	}
	mantissa_end := i
	if digits == 0 {
		return {}, fail(0, max(i, 2), "%s constant has no digits", is_hex ? "hexadecimal" : "decimal")
	}

	// Exponent: e/E for decimal, p/P for hexadecimal.
	if i < len(text) && (is_hex ? (text[i] == 'p' || text[i] == 'P') : (text[i] == 'e' || text[i] == 'E')) {
		exponent_start := i
		i += 1
		if i < len(text) && (text[i] == '+' || text[i] == '-') {
			i += 1
		}
		exponent_digits := 0
		for i < len(text) && text[i] >= '0' && text[i] <= '9' {
			exponent_digits += 1
			i += 1
		}
		if exponent_digits == 0 {
			return {}, fail(exponent_start, i - exponent_start, "exponent has no digits")
		}
		is_float = true
	} else if is_hex && is_float {
		return {}, fail(0, i, "hexadecimal floating constant requires an exponent")
	}

	suffix := text[i:]
	if is_float {
		number.kind = .Float
		switch suffix {
		case "":
			number.float_suffix = .None
		case "f", "F":
			number.float_suffix = .F
		case "l", "L":
			number.float_suffix = .L
		case:
			return {}, fail(i, len(suffix), "invalid suffix '%s' on floating constant", suffix)
		}
		return number, nil
	}

	number.kind = .Integer
	ok: bool
	number.int_suffix, ok = int_suffix_parse(suffix)
	if !ok {
		return {}, fail(i, len(suffix), "invalid suffix '%s' on integer constant", suffix)
	}

	number.base = .Decimal
	if is_hex {
		number.base = .Hex
	} else if mantissa_end - digits_start > 1 && text[0] == '0' {
		number.base = .Octal
	}
	radix: u64 = number.base == .Hex ? 16 : (number.base == .Octal ? 8 : 10)
	for j in digits_start ..< mantissa_end {
		digit := u64(hex_digit_value(text[j]))
		if digit >= radix {
			return {}, fail(j, 1, "invalid digit '%c' in octal constant", text[j])
		}
		if number.value > (max(u64) - digit) / radix {
			return {}, fail(0, len(text), "integer constant is too large")
		}
		number.value = number.value * radix + digit
	}
	return number, nil
}

// int_suffix_parse accepts u, l, ll and their combinations in either order. A
// pair of l must have the same case (lL is not valid).
@(private = "file")
int_suffix_parse :: proc(suffix: string) -> (IntSuffix, bool) {
	switch suffix {
	case "":
		return .None, true
	case "u", "U":
		return .U, true
	case "l", "L":
		return .L, true
	case "ul", "uL", "Ul", "UL", "lu", "lU", "Lu", "LU":
		return .UL, true
	case "ll", "LL":
		return .LL, true
	case "ull", "uLL", "Ull", "ULL", "llu", "llU", "LLu", "LLU":
		return .ULL, true
	}
	return .None, false
}

is_hex_digit :: proc(c: u8) -> bool {
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

hex_digit_value :: proc(c: u8) -> int {
	switch {
	case c >= '0' && c <= '9':
		return int(c - '0')
	case c >= 'a' && c <= 'f':
		return int(c - 'a') + 10
	case:
		return int(c - 'A') + 10
	}
}
