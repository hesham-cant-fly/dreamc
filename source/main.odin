package main

import "core:fmt"
import "core:os"
import "core:strings"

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
	case .Check:
		os.exit(command_check(options.files[0], options.include_dirs))
	case .Ast:
		os.exit(command_ast(options.files[0], options.include_dirs, options.check))
	case .Tokens:
		os.exit(command_tokens(options.files[0], options.preprocess, options.include_dirs))
	case .Preprocess:
		os.exit(command_preprocess(options.files[0], options.include_dirs))
	case .Compile:
		fmt.eprintln("Error: compiling is not implemented yet")
		os.exit(1)
	}
}

// Front is what the commands that look at tokens need: the files, the
// diagnostics and the pool.
Front :: struct {
	manager: SourceManager,
	diags:   Diagnostics,
	pool:    Pool,
	id:      SourceId,
}

// front_init loads the file. On failure it prints why and returns false.
front_init :: proc(front: ^Front, path: string) -> bool {
	source_manager_init(&front.manager)
	id, load_error := source_load(&front.manager, path)
	if load_error != nil {
		fmt.eprintfln("Error: can't read '%s': %v", path, load_error)
		source_manager_destroy(&front.manager)
		return false
	}
	front.id = id
	diagnostics_init(&front.diags, &front.manager)
	front.diags.panic_on_errors = false // exit with a code instead of a stack trace
	pool_init(&front.pool)
	return true
}

front_destroy :: proc(front: ^Front) {
	pool_destroy(&front.pool)
	diagnostics_destroy(&front.diags)
	source_manager_destroy(&front.manager)
}

// command_tokens prints one line per token: line:column, kind and text. With
// `preprocess` the tokens are the ones after preprocessing. It returns the exit
// code. Errors are reported on stderr and make the exit code 1 (the tokens that
// could be read are still printed).
command_tokens :: proc(path: string, preprocess: bool, include_dirs: []string) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	if preprocess {
		pp: Preprocessor
		pp_init(&pp, &front.diags, front.id, &front.pool)
		pp.include_dirs = include_dirs
		defer pp_destroy(&pp)
		dump_pp_tokens(&out, &pp)
	} else {
		lexer: Lexer
		lexer_init(&lexer, &front.diags, front.id, &front.pool)
		dump_tokens(&out, &lexer)
	}
	fmt.print(strings.to_string(out))
	// The lexer or the preprocessor already printed the "aborting" summary.
	return diag_has_errors(&front.diags) ? 1 : 0
}

// command_preprocess prints the file after preprocessing.
command_preprocess :: proc(path: string, include_dirs: []string) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool)
	pp.include_dirs = include_dirs
	defer pp_destroy(&pp)

	out := strings.builder_make()
	defer strings.builder_destroy(&out)

	dump_preprocessed(&out, &pp)
	fmt.print(strings.to_string(out))
	return diag_has_errors(&front.diags) ? 1 : 0
}

// command_ast prints the abstract syntax tree of the file as JSON, what --ast
// shows. With `check` the tree is type checked first, so the nodes carry their
// types. It returns the exit code.
command_ast :: proc(path: string, include_dirs: []string, check: bool) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool)
	pp.include_dirs = include_dirs
	defer pp_destroy(&pp)

	ast: Ast
	ast_init(&ast)
	defer ast_destroy(&ast)

	parser: Parser
	parser_init(&parser, &pp, &ast)
	defer parser_destroy(&parser)
	if !parser_parse(&parser) {
		diag_abort_if_errors(&front.diags)
		return 1
	}

	if check {
		sema: Sema
		if !sema_check(&sema, &ast, &front.pool, &front.diags) {
			diag_abort_if_errors(&front.diags)
			return 1
		}
	}

	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	dump_ast_json(&out, &ast, &front.pool, &front.manager)
	fmt.print(strings.to_string(out))
	return 0
}

// command_check parses and checks the file, printing the diagnostics, and
// returns the exit code: 1 when there was an error.
command_check :: proc(path: string, include_dirs: []string) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool)
	pp.include_dirs = include_dirs
	defer pp_destroy(&pp)

	ast: Ast
	ast_init(&ast)
	defer ast_destroy(&ast)

	parser: Parser
	parser_init(&parser, &pp, &ast)
	defer parser_destroy(&parser)
	if !parser_parse(&parser) {
		diag_abort_if_errors(&front.diags)
		return 1
	}

	sema: Sema
	if !sema_check(&sema, &ast, &front.pool, &front.diags) {
		diag_abort_if_errors(&front.diags)
		return 1
	}
	return 0
}
