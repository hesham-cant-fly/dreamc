package unit

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

@(test)
test_number_integers :: proc(t: ^testing.T) {
	cases := [?]struct {
		text:   string,
		value:  u64,
		base:   dreamc.IntBase,
		suffix: dreamc.IntSuffix,
	}{
		{"0", 0, .Decimal, .None},
		{"42", 42, .Decimal, .None},
		{"052", 42, .Octal, .None},
		{"0x2A", 42, .Hex, .None},
		{"0XfF", 255, .Hex, .None},
		{"42u", 42, .Decimal, .U},
		{"42L", 42, .Decimal, .L},
		{"42ul", 42, .Decimal, .UL},
		{"42LU", 42, .Decimal, .UL},
		{"42ll", 42, .Decimal, .LL},
		{"42ULL", 42, .Decimal, .ULL},
		{"42llu", 42, .Decimal, .ULL},
		{"0x1e", 30, .Hex, .None},
		{"18446744073709551615", max(u64), .Decimal, .None},
		{"0xFFFFFFFFFFFFFFFF", max(u64), .Hex, .None},
	}
	for c in cases {
		number, error := dreamc.number_parse(c.text)
		_, failed := error.?
		testing.expectf(t, !failed, "%q should be valid", c.text)
		testing.expect_value(t, number.kind, dreamc.NumberKind.Integer)
		testing.expectf(t, number.value == c.value, "%q: value %d, want %d", c.text, number.value, c.value)
		testing.expectf(t, number.base == c.base, "%q: base %v, want %v", c.text, number.base, c.base)
		testing.expectf(t, number.int_suffix == c.suffix, "%q: suffix %v, want %v", c.text, number.int_suffix, c.suffix)
	}
}

@(test)
test_number_floats :: proc(t: ^testing.T) {
	cases := [?]struct {
		text:   string,
		suffix: dreamc.FloatSuffix,
	}{
		{"1.5", .None},
		{".5", .None},
		{"1.", .None},
		{"1e9", .None},
		{"1E-9f", .F},
		{"2.5e+3L", .L},
		{"09.5", .None}, // decimal digits, so not an octal error
		{"0x1p3", .None},
		{"0x1.8p-1", .None},
		{"0x.8P1f", .F},
	}
	for c in cases {
		number, error := dreamc.number_parse(c.text)
		_, failed := error.?
		testing.expectf(t, !failed, "%q should be valid", c.text)
		testing.expectf(t, number.kind == .Float, "%q should be a float", c.text)
		testing.expectf(t, number.float_suffix == c.suffix, "%q: suffix %v, want %v", c.text, number.float_suffix, c.suffix)
	}
}

@(test)
test_number_errors :: proc(t: ^testing.T) {
	cases := [?]struct {
		text:    string,
		message: string,
		offset:  int,
		length:  int,
	}{
		{"08", "invalid digit '8' in octal constant", 1, 1},
		{"0129", "invalid digit '9' in octal constant", 3, 1},
		{"0x", "hexadecimal constant has no digits", 0, 2},
		{"0xg", "hexadecimal constant has no digits", 0, 2},
		{"1e", "exponent has no digits", 1, 1},
		{"1e+", "exponent has no digits", 1, 2},
		{"0x1p", "exponent has no digits", 3, 1},
		{"0x1.8", "hexadecimal floating constant requires an exponent", 0, 5},
		{"12abc", "invalid suffix 'abc' on integer constant", 2, 3},
		{"0b101", "invalid suffix 'b101' on integer constant", 1, 4},
		{"42lL", "invalid suffix 'lL' on integer constant", 2, 2},
		{"42uu", "invalid suffix 'uu' on integer constant", 2, 2},
		{"42lll", "invalid suffix 'lll' on integer constant", 2, 3},
		{"0x1e+5", "invalid suffix '+5' on integer constant", 4, 2},
		{"1.2.3", "invalid suffix '.3' on floating constant", 3, 2},
		{"1.5u", "invalid suffix 'u' on floating constant", 3, 1},
		{"1.5ff", "invalid suffix 'ff' on floating constant", 3, 2},
		{"18446744073709551616", "integer constant is too large", 0, 20},
		{"0x10000000000000000", "integer constant is too large", 0, 19},
	}
	for c in cases {
		_, error := dreamc.number_parse(c.text)
		problem, failed := error.?
		if !testing.expectf(t, failed, "%q should be an error", c.text) {
			continue
		}
		testing.expectf(t, problem.message == c.message, "%q: message %q, want %q", c.text, problem.message, c.message)
		testing.expectf(t, problem.offset == c.offset && problem.length == c.length, "%q: at %d+%d, want %d+%d", c.text, problem.offset, problem.length, c.offset, c.length)
	}
}

@(test)
test_lexer_keeps_a_number_that_is_not_a_constant :: proc(t: ^testing.T) {
	// A preprocessing number is wider than a constant (6.4.8), so the lexer keeps
	// one it cannot read as a constant and the reader of constants reports it.
	report, errors, tokens := report_of("a 08 b 1e c 12abc d 7")
	defer delete(tokens)
	testing.expect_value(t, errors, 0)
	testing.expect_value(t, len(tokens), 8) // a 08 b 1e c 12abc d 7
	testing.expect_value(t, tokens[1].kind, dreamc.TokenKind.PpNumber)
	testing.expect_value(t, tokens[3].kind, dreamc.TokenKind.PpNumber)
	testing.expect_value(t, tokens[5].kind, dreamc.TokenKind.PpNumber)
	testing.expect_value(t, tokens[7].kind, dreamc.TokenKind.Integer)
	testing.expect_value(t, len(report), 0)
}
