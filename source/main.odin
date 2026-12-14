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
		os.exit(command_check(options.files[0], options.include_dirs, options.standard))
	case .Ast:
		os.exit(command_ast(options.files[0], options.include_dirs, options.check, options.standard))
	case .Tokens:
		os.exit(command_tokens(options.files[0], options.preprocess, options.include_dirs, options.standard))
	case .Preprocess:
		os.exit(command_preprocess(options.files[0], options.include_dirs, options.standard))
	case .Compile:
		os.exit(command_compile(options))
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
command_tokens :: proc(path: string, preprocess: bool, include_dirs: []string, standard: Standard) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	if preprocess {
		pp: Preprocessor
		pp_init(&pp, &front.diags, front.id, &front.pool, standard)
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
command_preprocess :: proc(path: string, include_dirs: []string, standard: Standard) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool, standard)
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
command_ast :: proc(path: string, include_dirs: []string, check: bool, standard: Standard) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool, standard)
	pp.include_dirs = include_dirs
	defer pp_destroy(&pp)

	ast: Ast
	ast_init(&ast)
	defer ast_destroy(&ast)

	parser: Parser
	parser_init(&parser, &pp, &ast, standard)
	defer parser_destroy(&parser)
	parsed := parser_parse(&parser)

	if check {
		sema: Sema
		if !sema_check(&sema, &ast, &front.pool, &front.diags) {
			diag_abort_if_errors(&front.diags)
			return 1
		}
	}

	// With a syntax error the tree holds what could be read, which is printed
	// too: it shows where the parser gave up.
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	dump_ast_json(&out, &ast, &front.pool, &front.manager)
	fmt.print(strings.to_string(out))
	return parsed && !diag_has_errors(&front.diags) ? 0 : 1
}

// command_check parses and checks the file, printing the diagnostics, and
// returns the exit code: 1 when there was an error.
command_check :: proc(path: string, include_dirs: []string, standard: Standard) -> int {
	front: Front
	if !front_init(&front, path) {
		return 1
	}
	defer front_destroy(&front)

	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool, standard)
	pp.include_dirs = include_dirs
	defer pp_destroy(&pp)

	ast: Ast
	ast_init(&ast)
	defer ast_destroy(&ast)

	parser: Parser
	parser_init(&parser, &pp, &ast, standard)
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

// command_compile compiles the file into an executable, or prints its assembly
// with -S. It returns the exit code.
command_compile :: proc(options: Options) -> int {
	target, ok := compile_target(options)
	if !ok {
		return 2
	}
	front: Front
	if !front_init(&front, options.files[0]) {
		return 1
	}
	defer front_destroy(&front)
	if target.emit_object != nil {
		return compile_object(&front, options, target)
	}
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	if !compile_assembly(&front, options, target, &out) {
		return 1
	}
	return compile_emit(strings.to_string(out), options)
}

// compile_object builds a backend that writes its own object file: the object is
// written, then linked, or with -S the assembly LLVM makes of it is printed.
@(private = "file")
compile_object :: proc(front: ^Front, options: Options, target: Target) -> int {
	ast: Ast
	sema: Sema
	ok := compile_checked(front, options, &ast, &sema)
	defer ast_destroy(&ast)
	if !ok {
		return 1
	}
	defer sema_destroy(&sema)
	if options.assembly {
		out := strings.builder_make()
		defer strings.builder_destroy(&out)
		if !codegen_run_assembly(&ast, &front.pool, &front.diags, &sema, target, &out) {
			diag_abort_if_errors(&front.diags)
			return 1
		}
		fmt.print(strings.to_string(out))
		return 0
	}
	output := options.output == "" ? "a.out" : options.output
	object := fmt.tprintf("%s.o", output)
	defer os.remove(object)
	if !codegen_run_object(&ast, &front.pool, &front.diags, &sema, target, object) {
		diag_abort_if_errors(&front.diags)
		return 1
	}
	return link_object(object, output)
}

// link_object links an object file into an executable, the same way the assembly
// of the other backend is linked: freestanding, with the entry point the backend
// writes itself.
@(private = "file")
link_object :: proc(object, output: string) -> int {
	command := []string{"cc", "-nostdlib", "-static", "-o", output, object}
	process, start_err := os.process_start({command = command, stdout = os.stdout, stderr = os.stderr})
	if start_err != nil {
		fmt.eprintfln("Error: can't run %s: %v", command[0], start_err)
		return 1
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil {
		fmt.eprintfln("Error: %s failed: %v", command[0], wait_err)
		return 1
	}
	if !state.success {
		fmt.eprintln("Error: linking failed")
		return 1
	}
	return 0
}

// compile_target finds the target to generate code for.
@(private = "file")
compile_target :: proc(options: Options) -> (target: Target, ok: bool) {
	name := options.target == "" ? default_target_name() : options.target
	target, ok = target_find(name)
	if !ok {
		fmt.eprintfln("Error: unknown target '%s', the targets are %s", name, target_names())
	}
	return
}

// compile_assembly runs the front end and the code generator, and writes the
// assembly to out. It returns false when there was an error, already reported.
@(private = "file")
compile_assembly :: proc(front: ^Front, options: Options, target: Target, out: ^strings.Builder) -> bool {
	ast: Ast
	sema: Sema
	ok := compile_checked(front, options, &ast, &sema)
	defer ast_destroy(&ast)
	if !ok {
		return false
	}
	defer sema_destroy(&sema)
	codegen_run(&ast, &front.pool, &front.diags, &sema, target, out)
	if diag_has_errors(&front.diags) {
		diag_abort_if_errors(&front.diags)
		return false
	}
	return true
}

// compile_checked preprocesses, parses and checks the file.
@(private = "file")
compile_checked :: proc(front: ^Front, options: Options, ast: ^Ast, sema: ^Sema) -> bool {
	if !parse_program(front, options, ast) {
		return false
	}
	if sema_run(sema, ast, &front.pool, &front.diags) {
		return true
	}
	sema_destroy(sema)
	diag_abort_if_errors(&front.diags)
	return false
}

// parse_program preprocesses and parses the file into ast.
@(private = "file")
parse_program :: proc(front: ^Front, options: Options, ast: ^Ast) -> bool {
	pp: Preprocessor
	pp_init(&pp, &front.diags, front.id, &front.pool, options.standard)
	pp.include_dirs = options.include_dirs
	defer pp_destroy(&pp)
	ast_init(ast)
	parser: Parser
	parser_init(&parser, &pp, ast, options.standard)
	defer parser_destroy(&parser)
	if parser_parse(&parser) {
		return true
	}
	diag_abort_if_errors(&front.diags)
	return false
}

// compile_emit prints the assembly, or turns it into an executable.
@(private = "file")
compile_emit :: proc(assembly: string, options: Options) -> int {
	if options.assembly {
		fmt.print(assembly)
		return 0
	}
	output := options.output == "" ? "a.out" : options.output
	return assemble_and_link(assembly, output)
}

// assemble_and_link writes the assembly to a file, asks the system assembler and
// linker to turn it into an executable, and removes the assembly again.
assemble_and_link :: proc(assembly, output: string) -> int {
	source := fmt.tprintf("%s.s", output)
	if err := os.write_entire_file(source, assembly); err != nil {
		fmt.eprintfln("Error: can't write '%s': %v", source, err)
		return 1
	}
	defer os.remove(source)
	// A freestanding program: no C library, its own entry point.
	command := []string{"cc", "-nostdlib", "-static", "-o", output, source}
	process, start_err := os.process_start({command = command, stdout = os.stdout, stderr = os.stderr})
	if start_err != nil {
		fmt.eprintfln("Error: can't run %s: %v", command[0], start_err)
		return 1
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil {
		fmt.eprintfln("Error: %s failed: %v", command[0], wait_err)
		return 1
	}
	if !state.success {
		fmt.eprintln("Error: assembling or linking failed")
		return 1
	}
	return 0
}
