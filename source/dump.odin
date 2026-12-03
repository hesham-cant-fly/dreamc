package main

import "core:fmt"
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
