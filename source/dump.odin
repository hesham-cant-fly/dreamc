package main

import "core:fmt"
import "core:os"
import "core:strings"

// dump_tokens writes one line per token until Eof: line:column, kind and the
// text of the token. It is what --tokens prints, and what the golden tests
// compare against.
dump_tokens :: proc(b: ^strings.Builder, lexer: ^Lexer) {
	manager := lexer.diags.manager
	for !lexer_ended(lexer) {
		token := lexer_next(lexer)
		line := span_start_line(manager, token.span)
		column := span_start_column(manager, token.span)
		fmt.sbprintfln(b, "%d:%d\t%v\t%s", line, column, token.kind, lexer_text(lexer, token))
	}
}

// dump_pp_tokens is dump_tokens for the output of the preprocessor. Tokens that
// come out of a macro are placed at the macro use.
dump_pp_tokens :: proc(b: ^strings.Builder, pp: ^Preprocessor) {
	manager := pp.diags.manager
	for !pp_ended(pp) {
		token := pp_next(pp)
		place := pp_location(token)
		line := span_start_line(manager, place)
		column := span_start_column(manager, place)
		if place.source != pp.main {
			fmt.sbprintf(b, "%s:", source_path(manager, place.source))
		}
		fmt.sbprintfln(b, "%d:%d\t%v\t%s", line, column, token.kind, pp_text(pp, token))
	}
}

// MAX_BLANK_RUN is how many empty lines -E prints for a gap in the line numbers
// of the tokens. A bigger gap is shown with a file comment instead.
MAX_BLANK_RUN :: 8

dump_preprocessed :: proc(b: ^strings.Builder, pp: ^Preprocessor) {
	state := DumpState{first = true, current = pp.main, line = 1}
	for !pp_ended(pp) {
		dump_token(b, pp, pp_next(pp), &state)
	}
	if !state.first {
		strings.write_byte(b, '\n')
	}
}

// DumpState is what the preprocessed text remembers between two tokens.
@(private = "file")
DumpState :: struct {
	previous:              string, // the text of the token before
	previous_was_expanded: bool,
	first:                 bool,
	current:               SourceId, // the file the output is in
	line:                  int,      // the line of that file the output is on
}

// dump_token writes one token of the preprocessed text, with the space or the
// new line that comes before it.
@(private = "file")
dump_token :: proc(b: ^strings.Builder, pp: ^Preprocessor, token: Token, state: ^DumpState) {
	text := pp_text(pp, token)
	place := pp_location(token)
	if starts_output_line(token, place, state) {
		if !state.first {
			strings.write_byte(b, '\n')
		}
		dump_new_line(b, pp, place, state)
	} else if needs_space(pp, token, state) {
		strings.write_byte(b, ' ')
	}
	strings.write_string(b, text)
	state.previous = text
	state.previous_was_expanded = token.expanded
	state.first = false
}

// starts_output_line reports whether the token begins a line of the output.
@(private = "file")
starts_output_line :: proc(token: Token, place: Span, state: ^DumpState) -> bool {
	return state.first || token.at_line_start || place.source != state.current
}

// needs_space reports whether a space goes between the token and the one before.
@(private = "file")
needs_space :: proc(pp: ^Preprocessor, token: Token, state: ^DumpState) -> bool {
	if token.space_before {
		return true
	}
	if !token.expanded && !state.previous_was_expanded {
		return false
	}
	return would_paste(state.previous, pp_text(pp, token))
}

// dump_new_line starts a new line of the output: it prints where the token is
// when the file changed or the gap is too big, and the empty lines otherwise.
@(private = "file")
dump_new_line :: proc(b: ^strings.Builder, pp: ^Preprocessor, place: Span, state: ^DumpState) {
	manager := pp.diags.manager
	start_line := span_start_line(manager, place)
	switched := place.source != state.current
	missing := start_line - state.line
	empty := state.first ? missing : missing - 1
	if switched || empty > MAX_BLANK_RUN {
		dump_location_comment(b, manager, place.source, start_line)
	} else {
		dump_blank_lines(b, empty)
	}
	write_indent(b, manager, place)
	state.current = place.source
	state.line = start_line
}

// dump_blank_lines writes the empty lines that keep the line numbers right.
@(private = "file")
dump_blank_lines :: proc(b: ^strings.Builder, count: int) {
	for _ in 0 ..< max(count, 0) {
		strings.write_byte(b, '\n')
	}
}

// dump_location_comment writes the /*# file:line #*/ line that says where the
// tokens after it come from.
@(private = "file")
dump_location_comment :: proc(b: ^strings.Builder, manager: ^SourceManager, source: SourceId, line: int) {
	path := source_path(manager, source)
	if absolute, error := os.get_absolute_path(path, context.temp_allocator); error == nil {
		path = absolute
	}
	fmt.sbprintf(b, "/*# %s:%d #*/\n", path, line)
}

// write_indent writes the whitespace in front of the token at `place` on its
// line, as it is in the file. Anything else there (a comment) becomes a space.
@(private = "file")
write_indent :: proc(b: ^strings.Builder, manager: ^SourceManager, place: Span) {
	position := source_position(manager, place.source, place.start)
	text := source_line_text(manager, place.source, position.line)
	for i in 0 ..< min(position.column - 1, len(text)) {
		strings.write_byte(b, text[i] == '\t' ? '\t' : ' ')
	}
}

// would_paste reports whether writing a and b side by side could be read as
// something else than the two tokens. It errs on the side of a space.
@(private = "file")
would_paste :: proc(a, b: string) -> bool {
	if len(a) == 0 || len(b) == 0 {
		return false
	}
	x, y := a[len(a) - 1], b[0]
	if is_ident_char(x) && is_ident_char(y) {
		return true
	}
	// A preprocessing number takes digits, letters and points after it, and a sign
	// after the letter of an exponent, so "1e" and "+5" would read as one number
	// where the two tokens are what the program means (6.4.8).
	if is_number_part(x) && (is_ident_char(y) || y == '.') {
		return true
	}
	if (x == 'e' || x == 'E' || x == 'p' || x == 'P') && (y == '+' || y == '-') {
		return true
	}
	PUNCT :: "+-<>&|=!*/%^.:#"
	return strings.contains_rune(PUNCT, rune(x)) && strings.contains_rune(PUNCT, rune(y))
}

// is_number_part says whether a character may continue a preprocessing number.
@(private = "file")
is_number_part :: proc(c: u8) -> bool {
	return (c >= '0' && c <= '9') || c == '.'
}
