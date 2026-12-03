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

// dump_preprocessed writes the tokens back as text, the way -E prints them. A
// token that began a line in the file begins a line here, with the whitespace
// it had in front of it, and every token stays on its own line number: the
// lines of directives and of text that went away are empty lines. A token that
// had whitespace before it has a space. A space is also put where tokens that
// come out of a macro would otherwise run together into another token.
//
// A comment line says where the next token is, in the form
//
//   /*# <absolute-file-path>:<line> #*/
//
// when the text switches to another file than the one before (an #include was
// entered, or left again), and when more than MAX_BLANK_RUN lines would have
// to be empty. The text starts at line 1 of the main file, so a file with no
// #include and no big gap has no comment. A token that comes out of a macro
// counts for the file and the line of the macro use.
dump_preprocessed :: proc(b: ^strings.Builder, pp: ^Preprocessor) {
	manager := pp.diags.manager
	previous: string
	previous_was_expanded := false
	first := true
	current := pp.main
	// The line of the file that the output is on: the line of the first token of
	// the output line. Tokens that were joined from several lines (a backslash at
	// the end of a line, a comment with a line break) leave the output behind,
	// and the next line catches up with empty lines.
	line := 1
	for !pp_ended(pp) {
		token := pp_next(pp)
		text := pp_text(pp, token)
		place := pp_location(token)
		start_line := span_start_line(manager, place)
		switched := place.source != current
		if switched || (token.at_line_start && !first) || first {
			// The token goes first on its line. Say where it is when the file
			// changed or the gap is too big, or print the empty lines.
			current = place.source
			missing := start_line - line
			empty := first ? missing : missing - 1
			if !first {
				strings.write_byte(b, '\n')
			}
			if switched || empty > MAX_BLANK_RUN {
				path := source_path(manager, current)
				if absolute, error := os.get_absolute_path(path, context.temp_allocator); error == nil {
					path = absolute
				}
				fmt.sbprintf(b, "/*# %s:%d #*/\n", path, start_line)
			} else {
				for _ in 0 ..< max(empty, 0) {
					strings.write_byte(b, '\n')
				}
			}
			write_indent(b, manager, place)
			line = start_line
		} else if token.space_before || ((token.expanded || previous_was_expanded) && would_paste(previous, text)) {
			strings.write_byte(b, ' ')
		}
		strings.write_string(b, text)
		previous = text
		previous_was_expanded = token.expanded
		first = false
	}
	if !first {
		strings.write_byte(b, '\n')
	}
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
	PUNCT :: "+-<>&|=!*/%^.:#"
	return strings.contains_rune(PUNCT, rune(x)) && strings.contains_rune(PUNCT, rune(y))
}
