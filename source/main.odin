package main

import "core:fmt"
import "core:os"

main :: proc() {
	options, error := cli_parse(os.args[1:])
	if error != "" {
		fmt.eprintfln("Error: %s", error)
		fmt.eprint(USAGE)
		os.exit(2)
	}

	switch options.mode {
	case .Help:
		fmt.print(USAGE)
	case .Tokens:
		os.exit(command_tokens(options.files[0]))
	case .Compile:
		fmt.eprintln("Error: compiling is not implemented yet")
		os.exit(1)
	}
}

// command_tokens prints one line per token: line:column, kind and text. It
// returns the exit code. Lexical errors are reported on stderr and make the
// exit code 1 (the tokens that could be lexed are still printed).
command_tokens :: proc(path: string) -> int {
	manager: SourceManager
	source_manager_init(&manager)
	defer source_manager_destroy(&manager)

	id, load_error := source_load(&manager, path)
	if load_error != nil {
		fmt.eprintfln("Error: can't read '%s': %v", path, load_error)
		return 1
	}

	diags: Diagnostics
	diagnostics_init(&diags, &manager)
	defer diagnostics_destroy(&diags)
	diags.panic_on_errors = false // exit with a code instead of a stack trace

	pool: Pool
	pool_init(&pool)
	defer pool_destroy(&pool)

	lexer: Lexer
	lexer_init(&lexer, &diags, id, &pool)
	for !lexer_ended(&lexer) {
		token := lexer_next(&lexer)
		line := span_start_line(&manager, token.span)
		column := span_start_column(&manager, token.span)
		fmt.printfln("%d:%d\t%v\t%s", line, column, token.kind, lexer_text(&lexer, token))
	}
	// The lexer already printed the "aborting" summary when it reached Eof.
	return diag_has_errors(&diags) ? 1 : 0
}
