package main

import "core:fmt"
import "core:os"
import "core:strings"

main :: proc() {
	options, error := cli_parse(os.args[1:])
	if error != "" {
		fmt.eprintfln("Error: %s", error)
		print_usage(true)
		os.exit(2)
	}

	switch options.mode {
	case .Help:
		print_usage()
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

// print_usage prints the help message, which cli.odin writes from its table of
// options.
@(private = "file")
print_usage :: proc(to_error := false) {
	text := usage_text()
	defer delete(text)
	if to_error {
		fmt.eprint(text)
	} else {
		fmt.print(text)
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

// command_compile compiles the files into an executable, or prints their assembly
// with -S. A file that ends in .o is not compiled: it is linked as it is, which is
// how a program written here is joined to one another compiler built.
command_compile :: proc(options: Options) -> int {
	target, ok := compile_target(options)
	if !ok {
		return 2
	}
	if options.assembly {
		for path in options.files {
			if !print_assembly(path, options, target) {
				return 1
			}
		}
		return 0
	}
	if options.emit_llvm {
		return emit_llvm(options, target)
	}
	output := options.output == "" ? "a.out" : options.output
	objects := make([dynamic]string, context.temp_allocator)
	// The objects written here are the compiler's own and go away afterwards; the
	// ones named on the command line are not ours to remove.
	written := make([dynamic]string, context.temp_allocator)
	defer {
		for object in written {
			os.remove(object)
		}
	}
	for path in options.files {
		if strings.has_suffix(path, ".o") {
			append(&objects, path)
			continue
		}
		object := fmt.tprintf("%s.%d.o", output, len(objects))
		if !compile_file(path, options, target, object) {
			return 1
		}
		append(&objects, object)
		append(&written, object)
	}
	return link_objects(objects[:], output, options) ? 0 : 1
}

// compile_file compiles one file into one object.
@(private = "file")
compile_file :: proc(path: string, options: Options, target: Target, object: string) -> bool {
	front: Front
	if !front_init(&front, path) {
		return false
	}
	defer front_destroy(&front)
	ast: Ast
	sema: Sema
	ok := compile_checked(&front, options, &ast, &sema)
	defer ast_destroy(&ast)
	if !ok {
		return false
	}
	defer sema_destroy(&sema)
	// A backend that writes its own object writes it; one that writes assembly has
	// the system assembler turn it into an object.
	if target.emit_object != nil {
		if !codegen_run_object(&ast, &front.pool, &front.diags, &sema, target, object, options.hosted) {
			diag_abort_if_errors(&front.diags)
			return false
		}
		return true
	}
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	codegen_run(&ast, &front.pool, &front.diags, &sema, target, &out, options.hosted)
	if diag_has_errors(&front.diags) {
		diag_abort_if_errors(&front.diags)
		return false
	}
	return assemble_to_object(strings.to_string(out), object)
}

// emit_llvm prints the intermediate form of every file, which is what --emit-llvm
// shows. A backend that has no intermediate form says so instead of printing
// nothing.
@(private = "file")
emit_llvm :: proc(options: Options, target: Target) -> int {
	if target.emit_ir == nil {
		fmt.eprintfln(
			"Error: --emit-llvm needs a backend with an intermediate form, and the target '%s' has none",
			target.name,
		)
		return 2
	}
	for path in options.files {
		// The modules of several files follow one another, so each one says which
		// file it came from. The line is a comment to LLVM, so a module handed to
		// llvm-as on its own is still read as it stands.
		if len(options.files) > 1 {
			fmt.printfln("; %s", path)
		}
		if !print_ir(path, options, target) {
			return 1
		}
	}
	return 0
}

// print_ir prints the intermediate form of one file, which is what --emit-llvm
// shows.
@(private = "file")
print_ir :: proc(path: string, options: Options, target: Target) -> bool {
	front: Front
	if !front_init(&front, path) {
		return false
	}
	defer front_destroy(&front)
	ast: Ast
	sema: Sema
	ok := compile_checked(&front, options, &ast, &sema)
	defer ast_destroy(&ast)
	if !ok {
		return false
	}
	defer sema_destroy(&sema)
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	if !codegen_run_ir(&ast, &front.pool, &front.diags, &sema, target, &out, options.hosted) {
		diag_abort_if_errors(&front.diags)
		return false
	}
	return write_text(strings.to_string(out), options)
}

// write_text puts the text of one file where -o says, or on the output when -o is
// not given. Neither writes an executable, and neither links anything.
@(private = "file")
write_text :: proc(text: string, options: Options) -> bool {
	if options.output == "" {
		fmt.print(text)
		return true
	}
	if err := os.write_entire_file(options.output, text); err != nil {
		fmt.eprintfln("Error: can't write '%s': %v", options.output, err)
		return false
	}
	return true
}

// print_assembly prints the assembly of one file, which is what -S shows.
@(private = "file")
print_assembly :: proc(path: string, options: Options, target: Target) -> bool {
	front: Front
	if !front_init(&front, path) {
		return false
	}
	defer front_destroy(&front)
	ast: Ast
	sema: Sema
	ok := compile_checked(&front, options, &ast, &sema)
	defer ast_destroy(&ast)
	if !ok {
		return false
	}
	defer sema_destroy(&sema)
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	if target.emit_object != nil {
		if !codegen_run_assembly(&ast, &front.pool, &front.diags, &sema, target, &out, options.hosted) {
			diag_abort_if_errors(&front.diags)
			return false
		}
	} else {
		codegen_run(&ast, &front.pool, &front.diags, &sema, target, &out, options.hosted)
		if diag_has_errors(&front.diags) {
			diag_abort_if_errors(&front.diags)
			return false
		}
	}
	return write_text(strings.to_string(out), options)
}

// assemble_to_object writes the assembly of one file to a file and asks the system
// assembler to turn it into an object, which is then linked with the others.
@(private = "file")
assemble_to_object :: proc(assembly, object: string) -> bool {
	source := fmt.tprintf("%s.s", object)
	if err := os.write_entire_file(source, assembly); err != nil {
		fmt.eprintfln("Error: can't write '%s': %v", source, err)
		return false
	}
	defer os.remove(source)
	return run_command([]string{"as", "-o", object, source}, "assembling")
}

// link_objects joins the objects into one executable. A freestanding program
// brings its own entry point and asks for no C library, so it is linked with
// nothing else. A hosted one is started by the C library it names with -L: its
// crt1.o calls main and exits, and libc.a is what the program's calls resolve to.
@(private = "file")
link_objects :: proc(objects: []string, output: string, options: Options) -> bool {
	if options.hosted && len(options.library_dirs) == 0 {
		fmt.eprintln("Error: --hosted needs -L, the directory the C library is in")
		return false
	}
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "cc", "-static", "-nostdlib", "-o", output)
	if options.hosted {
		directory := options.library_dirs[0]
		append(&command, fmt.tprintf("%s/crt1.o", directory), fmt.tprintf("%s/crti.o", directory))
		defer append(&command, fmt.tprintf("%s/crtn.o", directory))
	}
	for object in objects {
		append(&command, object)
	}
	if options.hosted {
		for directory in options.library_dirs {
			append(&command, fmt.tprintf("-L%s", directory))
		}
		append(&command, "-lc", "-lgcc", "-lgcc_eh")
	}
	return run_command(command[:], "linking")
}

// run_command runs a program with its output going to this one's, and says whether
// it succeeded.
@(private = "file")
run_command :: proc(command: []string, what: string) -> bool {
	process, start_err := os.process_start({command = command, stdout = os.stdout, stderr = os.stderr})
	if start_err != nil {
		fmt.eprintfln("Error: can't run %s: %v", command[0], start_err)
		return false
	}
	state, wait_err := os.process_wait(process)
	if wait_err != nil {
		fmt.eprintfln("Error: %s failed: %v", command[0], wait_err)
		return false
	}
	if !state.success {
		fmt.eprintfln("Error: %s failed", what)
		return false
	}
	return true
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
	codegen_run(&ast, &front.pool, &front.diags, &sema, target, out, options.hosted)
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
	pp_command_line_macros(&pp, options.macros[:])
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

