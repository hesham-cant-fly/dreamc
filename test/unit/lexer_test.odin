package unit

import "core:fmt"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

Kind :: dreamc.TokenKind

// lexer_for sets up a lexer over source with its own source manager and
// diagnostics. Reports go into the returned diagnostics' sink instead of
// stderr and errors do not panic. Everything lives in the temp allocator.
lexer_for :: proc(lexer: ^dreamc.Lexer, source: string) -> ^dreamc.Diagnostics {
	manager := new(dreamc.SourceManager, context.temp_allocator)
	dreamc.source_manager_init(manager, context.temp_allocator)
	id := dreamc.source_add(manager, "test.c", source)
	out := new(strings.Builder, context.temp_allocator)
	strings.builder_init(out, context.temp_allocator)
	diags := new(dreamc.Diagnostics, context.temp_allocator)
	dreamc.diagnostics_init(diags, manager, context.temp_allocator)
	diags.sink = out
	diags.panic_on_errors = false
	pool := new(dreamc.Pool, context.temp_allocator)
	dreamc.pool_init(pool, context.temp_allocator)
	dreamc.lexer_init(lexer, diags, id, pool)
	return diags
}

// lex_all lexes the whole source and returns every token before Eof.
lex_all :: proc(source: string) -> [dynamic]dreamc.Token {
	tokens, _ := lex_with_diagnostics(source)
	return tokens
}

// lex_with_diagnostics is lex_all that also returns the diagnostics.
lex_with_diagnostics :: proc(source: string) -> ([dynamic]dreamc.Token, ^dreamc.Diagnostics) {
	lexer: dreamc.Lexer
	diags := lexer_for(&lexer, source)
	tokens: [dynamic]dreamc.Token
	for {
		token := dreamc.lexer_next(&lexer)
		if token.kind == .Eof {
			break
		}
		append(&tokens, token)
	}
	return tokens, diags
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
	lexer_for(&lexer, source)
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
	lexer_for(&lexer, "x")
	testing.expect_value(t, dreamc.lexer_next(&lexer).kind, Kind.Identifier)
	for _ in 0 ..< 5 {
		token := dreamc.lexer_next(&lexer)
		testing.expect_value(t, token.kind, Kind.Eof)
		testing.expect_value(t, token.span, dreamc.Span{source = 0, start = 1, end = 1})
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
	testing.expect_value(t, tokens[0].span, dreamc.Span{source = 0, start = 2, end = 4})
	testing.expect_value(t, tokens[1].span, dreamc.Span{source = 0, start = 5, end = 6})
	testing.expect_value(t, tokens[2].span, dreamc.Span{source = 0, start = 7, end = 9})
}

@(test)
test_integers :: proc(t: ^testing.T) {
	expect_kinds(t, "0 42 0x2A 0XFF 052 42u 42UL 42llu", {.Integer, .Integer, .Integer, .Integer, .Integer, .Integer, .Integer, .Integer})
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

// report_of lexes source and returns the text printed for its errors.
report_of :: proc(source: string) -> (report: string, errors: int, tokens: [dynamic]dreamc.Token) {
	diags: ^dreamc.Diagnostics
	tokens, diags = lex_with_diagnostics(source)
	return strings.to_string(diags.sink^), diags.error_count, tokens
}

@(test)
test_unterminated_things_are_errors :: proc(t: ^testing.T) {
	cases := [?]struct {
		source:  string,
		message: string,
	}{
		{"\"abc", "Error: unterminated string literal"},
		{"\"abc\nx", "Error: unterminated string literal"},
		{"'a", "Error: unterminated character constant"},
		{"a /* never closed", "Error: unterminated block comment"},
		{"\"abc\\", "Error: unterminated string literal"},
		{"u8\"abc", "Error: unterminated string literal"},
		{"''", "Error: empty character constant"},
	}
	for c in cases {
		report, errors, tokens := report_of(c.source)
		defer delete(tokens)
		testing.expectf(t, errors == 1, "%q: %d errors", c.source, errors)
		testing.expectf(t, strings.contains(report, c.message), "%q: report was %q", c.source, report)
	}
}

@(test)
test_errors_do_not_produce_tokens_and_lexing_continues :: proc(t: ^testing.T) {
	report, errors, tokens := report_of("\"abc\nx 'a\ny")
	defer delete(tokens)
	testing.expect_value(t, errors, 2)
	testing.expect_value(t, len(tokens), 2) // x and y
	testing.expect(t, strings.contains(report, "test.c:1:1"))
	testing.expect(t, strings.contains(report, "test.c:2:3"))
}

@(test)
test_unterminated_comment_span :: proc(t: ^testing.T) {
	tokens, diags := lex_with_diagnostics("a /* open")
	defer delete(tokens)
	testing.expect_value(t, len(tokens), 1)
	testing.expect_value(t, len(diags.items), 1)
	testing.expect_value(t, diags.items[0].span, dreamc.Span{source = 0, start = 2, end = 9})
}

@(test)
test_stray_bytes_are_reported_and_lexing_continues :: proc(t: ^testing.T) {
	report, errors, tokens := report_of("a @ b ` c \\ d")
	defer delete(tokens)
	testing.expect_value(t, errors, 3)
	testing.expect_value(t, len(tokens), 4)
	testing.expect(t, strings.contains(report, "Error: unexpected character '@'"))
	testing.expect(t, strings.contains(report, "Error: unexpected character '`'"))
	testing.expect(t, strings.contains(report, "Error: unexpected character '\\\\'"))
}

@(test)
test_run_of_stray_bytes_is_one_error :: proc(t: ^testing.T) {
	report, errors, tokens := report_of("x = @@@@ 1; `\\ y")
	defer delete(tokens)
	testing.expect_value(t, errors, 2)
	testing.expect_value(t, len(tokens), 5) // x = 1 ; y
	testing.expect(t, strings.contains(report, "test.c:1:5: Error: unexpected characters '@@@@'"))
	testing.expect(t, strings.contains(report, "  |     ^^^^\n"))
	testing.expect(t, strings.contains(report, "test.c:1:13: Error: unexpected characters '`\\'"))
}

@(test)
test_stray_run_stops_at_real_tokens :: proc(t: ^testing.T) {
	// The run ends at a punctuator, an identifier, a digit, a quote or a splice.
	for source in ([?]string{"@+", "@x", "@1", "@\"s\"", "@'c'", "@\\\n", "@ @"}) {
		report, errors, tokens := report_of(source)
		defer delete(tokens)
		testing.expectf(t, strings.contains(report, "unexpected character '@'"), "%q: %q", source, report)
		testing.expectf(t, errors == (source == "@ @" ? 2 : 1), "%q: %d errors", source, errors)
	}
}

@(test)
test_report_looks_right :: proc(t: ^testing.T) {
	report, _, tokens := report_of("int x;\n\tx = 3 @ 4;\n")
	defer delete(tokens)
	want := "test.c:2:8: Error: unexpected character '@'\n" +
	        "  |\n" +
	        "2 | \tx = 3 @ 4;\n" +
	        "  | \t      ^\n\n"
	testing.expect(t, strings.has_prefix(report, want))
	testing.expect(t, strings.has_suffix(report, "Error: aborting due to 1 error\n"))
}

@(test)
test_lexer_panics_at_eof_only_when_enabled :: proc(t: ^testing.T) {
	// With panic_on_errors off (as in these tests) reaching Eof just returns.
	lexer: dreamc.Lexer
	diags := lexer_for(&lexer, "@")
	testing.expect(t, dreamc.lexer_ended(&lexer))
	testing.expect(t, dreamc.diag_has_errors(diags))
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
	lexer_for(&lexer, source)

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
	lexer_for(&lexer, source)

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
	lexer_for(&lexer, source)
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
	lexer_for(&lexer, "a + b")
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
	lexer_for(&lexer, source)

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
	lexer_for(&lexer, "a b")
	dreamc.lexer_peek(&lexer)
	testing.expect_value(t, lexer.count, 3) // a, b, Eof
	testing.expect(t, lexer.done)
	dreamc.lexer_peek(&lexer)
	testing.expect_value(t, lexer.count, 3)
}

@(test)
test_lexer_ended :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	lexer_for(&lexer, "a b")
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
		lexer_for(&lexer, source)
		testing.expectf(t, dreamc.lexer_ended(&lexer), "%q should be ended", source)
	}
}

@(test)
test_lexer_ended_drives_a_loop_across_refills :: proc(t: ^testing.T) {
	source := repeated("x ", 200)
	defer delete(source)
	lexer: dreamc.Lexer
	lexer_for(&lexer, source)
	count := 0
	for !dreamc.lexer_ended(&lexer) {
		dreamc.lexer_next(&lexer)
		count += 1
	}
	testing.expect_value(t, count, 200)
}

@(test)
test_valid_escape_sequences :: proc(t: ^testing.T) {
	expect_kinds(t, `"\n\t\\\"\'\?\a\b\f\r\v \0 \12 \123 \x41 \xfFf \u00e9 \U0001F600 \u0024"`, {.String})
	expect_kinds(t, `'\n' '\'' '\x7f' '\101' u'\u00e9' L'\U0001F600'`, {.Char, .Char, .Char, .Char, .Char, .Char})
	expect_kinds(t, "\"a\\\nb\" 'x'", {.String, .Char}) // a line splice inside a string
}

@(test)
test_bad_escape_sequences :: proc(t: ^testing.T) {
	cases := [?]struct {
		source:  string,
		message: string,
		column:  string,
	}{
		{`"a\qb"`, "unknown escape sequence '\\q'", ":1:3:"},
		{`'\y'`, "unknown escape sequence '\\y'", ":1:2:"},
		{`"\x"`, "\\x used with no following hex digits", ":1:2:"},
		{`"\xg"`, "\\x used with no following hex digits", ":1:2:"},
		{`"\u12"`, "incomplete universal character name '\\u12'", ":1:2:"},
		{`"\U0001F6"`, "incomplete universal character name '\\U0001F6'", ":1:2:"},
		{`"\ud800"`, "invalid universal character name '\\ud800'", ":1:2:"},
		{`"\U00110000"`, "invalid universal character name '\\U00110000'", ":1:2:"},
		{`"\u0041"`, "invalid universal character name '\\u0041'", ":1:2:"},
	}
	for c in cases {
		report, errors, tokens := report_of(c.source)
		defer delete(tokens)
		testing.expectf(t, errors == 1, "%q: %d errors", c.source, errors)
		testing.expectf(t, len(tokens) == 0, "%q: should give no token", c.source)
		testing.expectf(t, strings.contains(report, c.column) && strings.contains(report, c.message), "%q: report was %q", c.source, report)
	}
}

@(test)
test_every_bad_escape_in_a_string_is_reported :: proc(t: ^testing.T) {
	report, errors, tokens := report_of(`"\q and \z" x`)
	defer delete(tokens)
	testing.expect_value(t, errors, 2)
	testing.expect_value(t, len(tokens), 1) // only x
	testing.expect(t, strings.contains(report, "'\\q'"))
	testing.expect(t, strings.contains(report, "'\\z'"))
}

@(test)
test_multi_character_constant_is_a_warning :: proc(t: ^testing.T) {
	tokens, diags := lex_with_diagnostics("'ab' 'a' '\\n' '\u00e9'")
	defer delete(tokens)
	testing.expect_value(t, len(tokens), 4) // the token is kept
	testing.expect_value(t, diags.error_count, 0)
	testing.expect_value(t, diags.warning_count, 1)
	testing.expect_value(t, diags.items[0].message, "multi-character character constant")
}

@(test)
test_valid_non_ascii_identifiers :: proc(t: ^testing.T) {
	// é, a CJK name, a character outside the BMP, and universal character names.
	for source in ([?]string{"caf\u00e9", "\u540d\u524d", "x\U0001F600", "a\\u00e9b", "\\u00e9", "\\U000000e9x", "x\\u0301"}) {
		tokens, diags := lex_with_diagnostics(source)
		defer delete(tokens)
		testing.expectf(t, diags.error_count == 0, "%q has errors", source)
		testing.expectf(t, len(tokens) == 1 && tokens[0].kind == .Identifier, "%q: %d tokens", source, len(tokens))
		if len(tokens) == 1 {
			testing.expect_value(t, tokens[0].span.end - tokens[0].span.start, len(source))
		}
	}
}

@(test)
test_invalid_utf8_in_identifier_is_an_error :: proc(t: ^testing.T) {
	report, errors, tokens := report_of("ab\xffcd \xc3 y")
	defer delete(tokens)
	testing.expect_value(t, errors, 2)
	testing.expect_value(t, len(tokens), 1) // only y
	testing.expect(t, strings.contains(report, "invalid UTF-8 byte 0xFF in identifier"))
	testing.expect(t, strings.contains(report, "invalid UTF-8 byte 0xC3 in identifier"))
}

@(test)
test_characters_annex_d_does_not_allow :: proc(t: ^testing.T) {
	// U+00D7 (multiplication sign), a combining mark first, and U+FFFE.
	report, errors, tokens := report_of("a\u00d7b \u0301x \uFFFE")
	defer delete(tokens)
	testing.expect_value(t, errors, 3)
	testing.expect_value(t, len(tokens), 0)
	testing.expect(t, strings.contains(report, "character U+00D7 is not allowed in an identifier"))
	testing.expect(t, strings.contains(report, "character U+0301 is not allowed at the start of an identifier"))
	testing.expect(t, strings.contains(report, "character U+FFFE is not allowed at the start of an identifier"))
}

@(test)
test_bad_universal_character_names_in_identifiers :: proc(t: ^testing.T) {
	report, errors, tokens := report_of("a\\u12 b\\u0041 \\u0301 c\\UFFFFFFFF d")
	defer delete(tokens)
	testing.expect_value(t, errors, 4)
	testing.expect_value(t, len(tokens), 1) // only d
	testing.expect(t, strings.contains(report, "incomplete universal character name '\\u12'"))
	testing.expect(t, strings.contains(report, "universal character name '\\u0041' is not allowed in an identifier"))
	testing.expect(t, strings.contains(report, "universal character name '\\u0301' is not allowed at the start of an identifier"))
	testing.expect(t, strings.contains(report, "universal character name '\\UFFFFFFFF' is not allowed in an identifier"))
}

// first_token lexes source and returns its first token with the pool that
// holds its name.
first_token :: proc(source: string) -> (dreamc.Token, ^dreamc.Pool) {
	lexer: dreamc.Lexer
	lexer_for(&lexer, source)
	return dreamc.lexer_next(&lexer), lexer.pool
}

@(test)
test_identifiers_are_interned_by_name :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	lexer_for(&lexer, "foo bar foo + int")
	a := dreamc.lexer_next(&lexer)
	b := dreamc.lexer_next(&lexer)
	c := dreamc.lexer_next(&lexer)
	plus := dreamc.lexer_next(&lexer)
	keyword := dreamc.lexer_next(&lexer)
	testing.expect_value(t, dreamc.pool_string(lexer.pool, a.name), "foo")
	testing.expect_value(t, dreamc.pool_string(lexer.pool, b.name), "bar")
	testing.expect(t, a.name == c.name)
	testing.expect(t, a.name != b.name)
	testing.expect_value(t, plus.name, dreamc.NULL_STRING)
	testing.expect_value(t, keyword.name, dreamc.NULL_STRING)
}

@(test)
test_escaped_and_written_identifiers_are_the_same_name :: proc(t: ^testing.T) {
	lexer: dreamc.Lexer
	lexer_for(&lexer, "caf\u00e9 caf\\u00e9 caf\\U000000E9 x\\u00e9")
	first := dreamc.lexer_next(&lexer)
	second := dreamc.lexer_next(&lexer)
	third := dreamc.lexer_next(&lexer)
	other := dreamc.lexer_next(&lexer)
	testing.expect_value(t, dreamc.pool_string(lexer.pool, first.name), "caf\u00e9")
	testing.expect(t, first.name == second.name)
	testing.expect(t, first.name == third.name)
	testing.expect(t, first.name != other.name)
}

@(test)
test_string_literal_values :: proc(t: ^testing.T) {
	cases := [?]struct {
		source: string,
		want:   string,
	} {
		{`"abc"`, "abc"},
		{`""`, ""},
		{`"a\nb\t\\\"\'\?"`, "a\nb\t\\\"'?"},
		{`"\x41\102\0"`, "AB\x00"},
		{`"\xff"`, "\xff"},
		{`"\u00e9\U0001F600"`, "\u00e9\U0001F600"},
		{"\"caf\u00e9\"", "caf\u00e9"},
		{"\"a\\\nb\"", "ab"}, // a line splice is not a character
		{`u8"\u00e9"`, "\u00e9"},
		{`u"a\u00e9"`, "a\x00\xe9\x00"},
		{`u"\U0001F600"`, "\x3d\xd8\x00\xde"}, // a surrogate pair
		{`U"a"`, "a\x00\x00\x00"},
		{`L"\x41"`, "A\x00\x00\x00"},
	}
	for c in cases {
		token, pool := first_token(c.source)
		testing.expectf(t, token.kind == .String, "%q: %v", c.source, token.kind)
		testing.expectf(t, dreamc.pool_string(pool, token.name) == c.want, "%q: got %q, want %q", c.source, dreamc.pool_string(pool, token.name), c.want)
	}
	lexer: dreamc.Lexer
	lexer_for(&lexer, `"same" "same" "other"`)
	one := dreamc.lexer_next(&lexer)
	two := dreamc.lexer_next(&lexer)
	three := dreamc.lexer_next(&lexer)
	testing.expect(t, one.name == two.name)
	testing.expect(t, one.name != three.name)
}

@(test)
test_char_constant_values :: proc(t: ^testing.T) {
	cases := [?]struct {
		source: string,
		want:   i64,
	} {
		{`'a'`, 'a'},
		{`'\n'`, 10},
		{`'\0'`, 0},
		{`'\x41'`, 65},
		{`'\101'`, 65},
		{`'\\'`, '\\'},
		{`'\''`, '\''},
		{`'\xff'`, -1}, // plain char is signed
		{`'ab'`, 'a' << 8 | 'b'},
		{"'\u00e9'", 0xC3 << 8 | 0xA9}, // two UTF-8 bytes, shifted into an int
		{`u8'a'`, 'a'},
		{`u'\u00e9'`, 0xE9},
		{`U'\U0001F600'`, 0x1F600},
		{`L'a'`, 'a'},
	}
	for c in cases {
		token, _ := first_token(c.source)
		testing.expectf(t, token.kind == .Char, "%q: %v", c.source, token.kind)
		testing.expectf(t, i64(token.value) == c.want, "%q: got %d, want %d", c.source, i64(token.value), c.want)
	}
}
