package unit

import "core:fmt"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

Kind :: dreamc.TokenKind

// lex_all lexes the whole source and returns every token before Eof.
lex_all :: proc(source: string) -> [dynamic]dreamc.Token {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)
	tokens: [dynamic]dreamc.Token
	for {
		token := dreamc.lexer_next(&lexer)
		if token.kind == .Eof {
			break
		}
		append(&tokens, token)
	}
	return tokens
}

expect_kinds :: proc(t: ^testing.T, source: string, expected: []Kind, loc := #caller_location) {
	tokens := lex_all(source)
	defer delete(tokens)
	if !testing.expect_value(t, len(tokens), len(expected), loc = loc) {
		return
	}
	for token, i in tokens {
		testing.expectf(t, token.kind == expected[i], "%q: token %d is %v, want %v", source, i, token.kind, expected[i], loc = loc)
	}
}

expect_texts :: proc(t: ^testing.T, source: string, expected: []string, loc := #caller_location) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)
	tokens := lex_all(source)
	defer delete(tokens)
	if !testing.expect_value(t, len(tokens), len(expected), loc = loc) {
		return
	}
	for token, i in tokens {
		text := dreamc.lexer_text(&lexer, token)
		testing.expectf(t, text == expected[i], "%q: token %d is %q, want %q", source, i, text, expected[i], loc = loc)
	}
}

@(test)
test_empty_and_whitespace :: proc(t: ^testing.T) {
	expect_kinds(t, "", {})
	expect_kinds(t, " \t\r\n\v\f ", {})
}

@(test)
test_eof_is_sticky :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, "x")
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Identifier)
	for _ in 0 ..< 5 {
		token := dreamc.lexer_next(&lexer)
		testing.expect_value(t, token.kind, Kind.Eof)
		testing.expect_value(t, token.span, dreamc.Span{source = dreamc.NO_SOURCE, start = 1, end = 1})
	}
}

@(test)
test_identifiers_and_keywords :: proc(t: ^testing.T) {
	expect_kinds(t, "int main _x9 $y whilex while", {.KwInt, .Identifier, .Identifier, .Identifier, .Identifier, .KwWhile})
	expect_kinds(t, "_Bool _Static_assert _Thread_local _Alignas", {.KwBool, .KwStaticAssert, .KwThreadLocal, .KwAlignas})
	expect_texts(t, "foo_bar  baz1", {"foo_bar", "baz1"})
}

@(test)
test_spans :: proc(t: ^testing.T) {
	tokens := lex_all("  ab + 12")
	defer delete(tokens)
	testing.expect_value(t, len(tokens), 3)
	testing.expect_value(t, tokens[0].span, dreamc.Span{source = dreamc.NO_SOURCE, start = 2, end = 4})
	testing.expect_value(t, tokens[1].span, dreamc.Span{source = dreamc.NO_SOURCE, start = 5, end = 6})
	testing.expect_value(t, tokens[2].span, dreamc.Span{source = dreamc.NO_SOURCE, start = 7, end = 9})
}

@(test)
test_integers :: proc(t: ^testing.T) {
	expect_kinds(t, "0 42 0x2A 0XFF 052 42u 42UL 42llu 0b101", {.Integer, .Integer, .Integer, .Integer, .Integer, .Integer, .Integer, .Integer, .Integer})
	expect_texts(t, "0x2A 42ul", {"0x2A", "42ul"})
}

@(test)
test_floats :: proc(t: ^testing.T) {
	expect_kinds(t, "1.5 .5 5. 1e9 1E-3 2.5e+10f 0x1p3 0x1.8P-2 1.0L", {.Float, .Float, .Float, .Float, .Float, .Float, .Float, .Float, .Float})
	expect_texts(t, "1e+5 0x1p-3", {"1e+5", "0x1p-3"})
}

@(test)
test_hex_e_is_a_digit :: proc(t: ^testing.T) {
	expect_kinds(t, "0x1e 0xE1 0xABCDEF", {.Integer, .Integer, .Integer})
}

@(test)
test_number_then_operator :: proc(t: ^testing.T) {
	expect_kinds(t, "1+2", {.Integer, .Plus, .Integer})
	expect_kinds(t, "a.b", {.Identifier, .Dot, .Identifier})
	expect_kinds(t, "x=.5", {.Identifier, .Assign, .Float})
}

@(test)
test_char_constants :: proc(t: ^testing.T) {
	expect_kinds(t, "'a' '\\n' '\\'' L'x' u'x' U'x' u8'x'", {.Char, .Char, .Char, .Char, .Char, .Char, .Char})
	expect_texts(t, "'\\'' L'x'", {"'\\''", "L'x'"})
}

@(test)
test_strings :: proc(t: ^testing.T) {
	expect_kinds(t, "\"\" \"abc\" \"a\\\"b\" L\"w\" u\"w\" U\"w\" u8\"w\"", {.String, .String, .String, .String, .String, .String, .String})
	expect_texts(t, "\"a\\\"b\" u8\"w\"", {"\"a\\\"b\"", "u8\"w\""})
}

@(test)
test_prefix_letters_are_identifiers_without_quote :: proc(t: ^testing.T) {
	expect_kinds(t, "L u U u8 Lx u8x", {.Identifier, .Identifier, .Identifier, .Identifier, .Identifier, .Identifier})
}

@(test)
test_prefix_before_quote_stays_in_the_literal :: proc(t: ^testing.T) {
	expect_kinds(t, "L \"a\"", {.Identifier, .String})
	expect_kinds(t, "u8'a'", {.Char})
}

@(test)
test_punctuators :: proc(t: ^testing.T) {
	expect_kinds(t, "[ ] ( ) { } . -> ++ -- & * + - ~ !", {
		.LBracket, .RBracket, .LParen, .RParen, .LBrace, .RBrace, .Dot, .Arrow,
		.PlusPlus, .MinusMinus, .Amp, .Star, .Plus, .Minus, .Tilde, .Bang,
	})
	expect_kinds(t, "/ % << >> < > <= >= == != ^ | && || ? : ; ...", {
		.Slash, .Percent, .Shl, .Shr, .Lt, .Gt, .Le, .Ge, .EqEq, .NotEq,
		.Caret, .Pipe, .AmpAmp, .PipePipe, .Question, .Colon, .Semicolon, .Ellipsis,
	})
	expect_kinds(t, "= *= /= %= += -= <<= >>= &= ^= |= , # ##", {
		.Assign, .StarAssign, .SlashAssign, .PercentAssign, .PlusAssign, .MinusAssign,
		.ShlAssign, .ShrAssign, .AmpAssign, .CaretAssign, .PipeAssign, .Comma, .Hash, .HashHash,
	})
}

@(test)
test_maximal_munch :: proc(t: ^testing.T) {
	expect_kinds(t, "a+++b", {.Identifier, .PlusPlus, .Plus, .Identifier})
	expect_kinds(t, "a---b", {.Identifier, .MinusMinus, .Minus, .Identifier})
	expect_kinds(t, "x>>=1", {.Identifier, .ShrAssign, .Integer})
	expect_kinds(t, "x<<<=", {.Identifier, .Shl, .Le})
	expect_kinds(t, "....", {.Ellipsis, .Dot})
	expect_kinds(t, "..", {.Dot, .Dot})
	expect_kinds(t, "a->b", {.Identifier, .Arrow, .Identifier})
	expect_kinds(t, "a&&&b", {.Identifier, .AmpAmp, .Amp, .Identifier})
}

@(test)
test_digraphs :: proc(t: ^testing.T) {
	expect_kinds(t, "<: :> <% %> %: %:%:", {.LBracket, .RBracket, .LBrace, .RBrace, .Hash, .HashHash})
	expect_texts(t, "<: %:%:", {"<:", "%:%:"})
}

@(test)
test_comments :: proc(t: ^testing.T) {
	expect_kinds(t, "a // comment\nb", {.Identifier, .Identifier})
	expect_kinds(t, "a /* one */ b /* two\nlines */ c", {.Identifier, .Identifier, .Identifier})
	expect_kinds(t, "a//x", {.Identifier})
	expect_kinds(t, "a/**/b", {.Identifier, .Identifier})
	expect_kinds(t, "a /* ** / */ b", {.Identifier, .Identifier})
	expect_kinds(t, "// only a comment", {})
	expect_kinds(t, "a / b", {.Identifier, .Slash, .Identifier})
}

@(test)
test_comment_markers_inside_literals :: proc(t: ^testing.T) {
	expect_kinds(t, "\"// no\" '/' \"/* no */\"", {.String, .Char, .String})
}

@(test)
test_line_continuation :: proc(t: ^testing.T) {
	expect_kinds(t, "a \\\n b", {.Identifier, .Identifier})
	expect_kinds(t, "a \\\r\n b", {.Identifier, .Identifier})
	expect_kinds(t, "// c \\\n still comment\nx", {.Identifier})
}

@(test)
test_unterminated_things_are_invalid :: proc(t: ^testing.T) {
	expect_kinds(t, "\"abc", {.Invalid})
	expect_kinds(t, "\"abc\nx", {.Invalid, .Identifier})
	expect_kinds(t, "'a", {.Invalid})
	expect_kinds(t, "a /* never closed", {.Identifier, .Invalid})
	expect_kinds(t, "\"abc\\", {.Invalid})
}

@(test)
test_unterminated_comment_span :: proc(t: ^testing.T) {
	tokens := lex_all("a /* open")
	defer delete(tokens)
	testing.expect_value(t, len(tokens), 2)
	testing.expect_value(t, tokens[1].kind, Kind.Invalid)
	testing.expect_value(t, tokens[1].span, dreamc.Span{source = dreamc.NO_SOURCE, start = 2, end = 9})
}

@(test)
test_stray_bytes_are_invalid_and_lexing_continues :: proc(t: ^testing.T) {
	expect_kinds(t, "a @ b ` c \\ d", {.Identifier, .Invalid, .Identifier, .Invalid, .Identifier, .Invalid, .Identifier})
}

@(test)
test_utf8_in_identifiers :: proc(t: ^testing.T) {
	expect_texts(t, "caf\u00e9 x", {"caf\u00e9", "x"})
}

@(test)
test_a_function :: proc(t: ^testing.T) {
	source := "int main(void) {\n\treturn 0; // done\n}\n"
	expect_kinds(t, source, {
		.KwInt, .Identifier, .LParen, .KwVoid, .RParen, .LBrace,
		.KwReturn, .Integer, .Semicolon, .RBrace,
	})
}

// repeated builds a source with `count` copies of `piece`.
repeated :: proc(piece: string, count: int) -> string {
	builder: strings.Builder
	for _ in 0 ..< count {
		strings.write_string(&builder, piece)
	}
	return strings.to_string(builder)
}

@(test)
test_buffer_fills_to_capacity_then_stops :: proc(t: ^testing.T) {
	source := repeated("x ", 200)
	defer delete(source)
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)

	testing.expect_value(t, lexer.count, 0)
	dreamc.lexer_peek(&lexer)
	testing.expect_value(t, lexer.count, dreamc.LEXER_BUFFER_SIZE)
	testing.expect_value(t, lexer.pos, 2 * dreamc.LEXER_BUFFER_SIZE - 1) // stopped after the 64th token
	testing.expect(t, !lexer.done)
}

@(test)
test_buffer_refills_only_when_empty :: proc(t: ^testing.T) {
	source := repeated("x ", 200)
	defer delete(source)
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)

	dreamc.lexer_next(&lexer)
	testing.expect_value(t, lexer.count, dreamc.LEXER_BUFFER_SIZE - 1)
	pos_after_first_fill := lexer.pos
	for _ in 1 ..< dreamc.LEXER_BUFFER_SIZE {
		dreamc.lexer_next(&lexer)
		testing.expect_value(t, lexer.pos, pos_after_first_fill) // nothing scanned while draining
	}
	testing.expect_value(t, lexer.count, 0)

	dreamc.lexer_next(&lexer) // empty, so this refills
	testing.expect_value(t, lexer.count, dreamc.LEXER_BUFFER_SIZE - 1)
	testing.expect(t, lexer.pos > pos_after_first_fill)
}

@(test)
test_many_tokens_come_out_in_order :: proc(t: ^testing.T) {
	// Several refills and a ring that wraps around: 1000 tokens, each its own index.
	builder: strings.Builder
	defer strings.builder_destroy(&builder)
	for i in 0 ..< 1000 {
		fmt.sbprintf(&builder, "%d ", i)
	}
	source := strings.to_string(builder)
	tokens := lex_all(source)
	defer delete(tokens)
	testing.expect_value(t, len(tokens), 1000)

	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)
	for token, i in tokens {
		expected := fmt.tprintf("%d", i)
		testing.expect_value(t, token.kind, Kind.Integer)
		testing.expect_value(t, dreamc.lexer_text(&lexer, token), expected)
	}
}

@(test)
test_exact_multiple_of_buffer_size :: proc(t: ^testing.T) {
	for n in ([?]int{63, 64, 65, 128}) {
		source := repeated("x ", n)
		tokens := lex_all(source)
		testing.expect_value(t, len(tokens), n)
		delete(tokens)
		delete(source)
	}
}

@(test)
test_peek_does_not_consume :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, "a + b")
	testing.expect_value(t, dreamc.lexer_peek(&lexer).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 1).kind, Kind.Plus)
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 2).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 3).kind, Kind.Eof)
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 40).kind, Kind.Eof)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Plus)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Eof)
}

@(test)
test_peek_across_a_refill :: proc(t: ^testing.T) {
	source := repeated("x + ", 100)
	defer delete(source)
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)

	// Drain 60 tokens, leaving 4 buffered, then look 10 ahead: forces a top-up.
	for _ in 0 ..< 60 {
		dreamc.lexer_next(&lexer)
	}
	testing.expect_value(t, lexer.count, 4)
	// Token 60 is x, 61 is +, so token 70 is x and 71 is +.
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 10).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_peek(&lexer, 11).kind, Kind.Plus)
	testing.expect_value(t, lexer.count, dreamc.LEXER_BUFFER_SIZE)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Plus)
}

@(test)
test_eof_scanned_once_into_buffer :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, "a b")
	dreamc.lexer_peek(&lexer)
	testing.expect_value(t, lexer.count, 3) // a, b, Eof
	testing.expect(t, lexer.done)
	dreamc.lexer_peek(&lexer)
	testing.expect_value(t, lexer.count, 3)
}

@(test)
test_lexer_ended :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, "a b")
	testing.expect(t, !dreamc.lexer_ended(&lexer))
	dreamc.lexer_next(&lexer)
	testing.expect(t, !dreamc.lexer_ended(&lexer))
	dreamc.lexer_next(&lexer)
	testing.expect(t, dreamc.lexer_ended(&lexer)) // only Eof is left
	testing.expect(t, dreamc.lexer_ended(&lexer))
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Eof)
	testing.expect(t, dreamc.lexer_ended(&lexer))
}

@(test)
test_lexer_ended_on_empty_input :: proc(t: ^testing.T) {
	for source in ([?]string{"", "   ", "// nothing\n", "/* nothing */"}) {
		lexer: dreamc.Lexer
		dreamc.lexer_init(&lexer, source)
		testing.expectf(t, dreamc.lexer_ended(&lexer), "%q should be ended", source)
	}
}

@(test)
test_lexer_ended_with_invalid_token_left :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, "@")
	testing.expect(t, !dreamc.lexer_ended(&lexer))
	dreamc.lexer_next(&lexer)
	testing.expect(t, dreamc.lexer_ended(&lexer))
}

@(test)
test_lexer_ended_drives_a_loop_across_refills :: proc(t: ^testing.T) {
	source := repeated("x ", 200)
	defer delete(source)
	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, source)
	count := 0
	for !dreamc.lexer_ended(&lexer) {
		dreamc.lexer_next(&lexer)
		count += 1
	}
	testing.expect_value(t, count, 200)
}
