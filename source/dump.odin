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

// dump_preprocessed writes the tokens back as text, the way -E prints them. A
// token that began a line in the file begins a line here, and a token that had
// whitespace before it has a space. A space is also put where tokens that come
// out of a macro would otherwise run together into another token.
//
// When the text switches to another file than the one before (an #include was
// entered, or left again) a comment line says where the next token is:
//
//   /*# <absolute-file-path>:<line> #*/
//
// The text starts in the main file, so a file without #include has no comment.
// A token that comes out of a macro counts for the file of the macro use.
dump_preprocessed :: proc(b: ^strings.Builder, pp: ^Preprocessor) {
	manager := pp.diags.manager
	previous: string
	previous_was_expanded := false
	first := true
	current := pp.main
	for !pp_ended(pp) {
		token := pp_next(pp)
		text := pp_text(pp, token)
		place := pp_location(token)
		if place.source != current {
			current = place.source
			if !first {
				strings.write_byte(b, '\n')
			}
			path := source_path(manager, current)
			if absolute, error := os.get_absolute_path(path, context.temp_allocator); error == nil {
				path = absolute
			}
			fmt.sbprintf(b, "/*# %s:%d #*/\n", path, span_start_line(manager, place))
			strings.write_string(b, text)
			previous = text
			previous_was_expanded = token.expanded
			first = false
			continue
		}
		if token.at_line_start && !first {
			strings.write_byte(b, '\n')
		} else if !first && (token.space_before || ((token.expanded || previous_was_expanded) && would_paste(previous, text))) {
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
