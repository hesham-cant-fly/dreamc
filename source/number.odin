package main

import "core:fmt"
import "core:strings"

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
	imaginary:    bool, // a floating constant with an i suffix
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

// NumberScan is the state of reading one numeric constant: where the digits
// start, where the mantissa ended, and what has been seen so far.
NumberScan :: struct {
	text:         string,
	index:        int,
	is_hex:       bool,
	digits_start: int,
	mantissa_end: int,
	is_float:     bool,
}

number_parse :: proc(text: string) -> (number: Number, error: Maybe(NumberError)) {
	scan := NumberScan{text = text, is_hex = has_hex_prefix(text)}
	if scan.is_hex {
		scan.index = 2
	}
	scan.digits_start = scan.index
	if problem := number_scan_mantissa(&scan); problem != nil {
		return {}, problem
	}
	if problem := number_scan_exponent(&scan); problem != nil {
		return {}, problem
	}
	if scan.is_float {
		return number_float(&scan)
	}
	return number_integer(&scan)
}

number_fail :: proc(offset, length: int, format: string, args: ..any) -> Maybe(NumberError) {
	return NumberError{message = fmt.tprintf(format, ..args), offset = offset, length = length}
}

has_hex_prefix :: proc(text: string) -> bool {
	return len(text) > 1 && text[0] == '0' && (text[1] == 'x' || text[1] == 'X')
}

// number_scan_mantissa reads the digits and the point of a constant.
number_scan_mantissa :: proc(scan: ^NumberScan) -> Maybe(NumberError) {
	digits := 0
	point := -1
	for scan.index < len(scan.text) {
		c := scan.text[scan.index]
		if scan.is_hex ? is_hex_digit(c) : (c >= '0' && c <= '9') {
			digits += 1
		} else if c == '.' && point < 0 {
			point = scan.index
			scan.is_float = true
		} else {
			break
		}
		scan.index += 1
	}
	scan.mantissa_end = scan.index
	if digits == 0 {
		return number_fail(0, max(scan.index, 2), "%s constant has no digits", scan.is_hex ? "hexadecimal" : "decimal")
	}
	return nil
}

// number_scan_exponent reads the exponent, which a hexadecimal constant must
// have to be a floating point one.
number_scan_exponent :: proc(scan: ^NumberScan) -> Maybe(NumberError) {
	if scan.index >= len(scan.text) {
		if scan.is_hex && scan.is_float {
			return number_fail(0, scan.index, "hexadecimal floating constant requires an exponent")
		}
		return nil
	}
	c := scan.text[scan.index]
	has_exponent := scan.is_hex ? (c == 'p' || c == 'P') : (c == 'e' || c == 'E')
	if !has_exponent {
		if scan.is_hex && scan.is_float {
			return number_fail(0, scan.index, "hexadecimal floating constant requires an exponent")
		}
		return nil
	}
	start := scan.index
	scan.index += 1
	if scan.index < len(scan.text) && (scan.text[scan.index] == '+' || scan.text[scan.index] == '-') {
		scan.index += 1
	}
	digits := 0
	for scan.index < len(scan.text) && scan.text[scan.index] >= '0' && scan.text[scan.index] <= '9' {
		digits += 1
		scan.index += 1
	}
	if digits == 0 {
		return number_fail(start, scan.index - start, "exponent has no digits")
	}
	scan.is_float = true
	return nil
}

// number_float finishes a floating point constant: only its suffix is left.
number_float :: proc(scan: ^NumberScan) -> (number: Number, error: Maybe(NumberError)) {
	suffix := scan.text[scan.index:]
	number.kind = .Float
	// The imaginary suffix comes after the one that gives the precision, so "1.5i"
	// is a double _Complex and "1.5fi" a float _Complex (6.4.4.2p4).
	imaginary := false
	if trimmed := strings.trim_right(suffix, "iI"); len(trimmed) != len(suffix) {
		imaginary = true
		suffix = trimmed
	}
	number.imaginary = imaginary
	switch suffix {
	case "":
		number.float_suffix = .None
	case "f", "F":
		number.float_suffix = .F
	case "l", "L":
		number.float_suffix = .L
	case:
		return {}, number_fail(scan.index, len(suffix), "invalid suffix '%s' on floating constant", suffix)
	}
	return number, nil
}

// number_integer finishes an integer constant: its suffix and its value.
number_integer :: proc(scan: ^NumberScan) -> (number: Number, error: Maybe(NumberError)) {
	suffix := scan.text[scan.index:]
	number.kind = .Integer
	ok: bool
	number.int_suffix, ok = int_suffix_parse(suffix)
	if !ok {
		return {}, number_fail(scan.index, len(suffix), "invalid suffix '%s' on integer constant", suffix)
	}
	number.base = integer_base(scan)
	if problem := number_read_digits(scan, &number); problem != nil {
		return {}, problem
	}
	return number, nil
}

integer_base :: proc(scan: ^NumberScan) -> IntBase {
	if scan.is_hex {
		return .Hex
	}
	if scan.mantissa_end - scan.digits_start > 1 && scan.text[0] == '0' {
		return .Octal
	}
	return .Decimal
}

// number_read_digits turns the digits of an integer constant into its value.
number_read_digits :: proc(scan: ^NumberScan, number: ^Number) -> Maybe(NumberError) {
	radix: u64 = 10
	if number.base == .Hex {
		radix = 16
	} else if number.base == .Octal {
		radix = 8
	}
	for j in scan.digits_start ..< scan.mantissa_end {
		digit := u64(hex_digit_value(scan.text[j]))
		if digit >= radix {
			return number_fail(j, 1, "invalid digit '%c' in octal constant", scan.text[j])
		}
		if number.value > (max(u64) - digit) / radix {
			return number_fail(0, len(scan.text), "integer constant is too large")
		}
		number.value = number.value * radix + digit
	}
	return nil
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
