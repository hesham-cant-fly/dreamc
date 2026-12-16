package main

// Command line of the compiler:
//
//   dreamc [file...]        compile the files into an executable, a.out
//   dreamc -S [file...]     print the assembly of the files
//   dreamc --emit-asm [file...]  the same as -S
//   dreamc --emit-llvm [file...] print the LLVM module of the files, for --target llvm
//   dreamc -S -o out.s [file]  write the assembly or the module to out.s
//   dreamc -o out [file...] write the executable to out
//   dreamc -o out a.c b.o   compile the C files and link them with the objects
//                           named, which is how a program is joined to a library
//   dreamc --target t [file]  build for the target t (llvm, or x86_64-linux)
//   dreamc -E [file]        print the file after preprocessing
//   dreamc --check [file]   check the file and print what is wrong with it
//   dreamc --ast [file]     print the abstract syntax tree of the file, as JSON
//   dreamc --ast --check [file]  the same tree, after type checking
//   dreamc --tokens [file]  print every token of the file
//   dreamc --tokens -E [file]  print every token after preprocessing
//   dreamc --std=c11 [file] which standard to compile (c99 or c11, c11 by default)
//   dreamc -I dir ...       also search dir for #include files (-Idir works too)
//   dreamc --help           print this usage

USAGE :: `usage:
  dreamc [file...]        compile the files into a.out
  dreamc -S [file...]     print the assembly of the files
  dreamc --emit-asm [file...]  the same as -S
  dreamc --emit-llvm [file...] print the LLVM module of the files, for the llvm
                          target
  dreamc -S -o out.s [file]  write the assembly to out.s instead of the output
  dreamc --emit-llvm -o out.ll [file]  the same for the module
  dreamc -o out [file...] write the executable to out
  dreamc -o out a.c b.o   compile the C files, link them with the objects given
                          (a file that ends in .o is linked, not compiled)
  dreamc --target NAME    build for a target: llvm or x86_64-linux (see --help)
  dreamc -E [file]        print the file after preprocessing
  dreamc --check [file]   check the file, print the errors and warnings
  dreamc --ast [file]     display the abstract syntax tree of the file, as JSON
  dreamc --ast --check [file]  the same tree, after type checking
  dreamc --tokens [file]  display all the tokens of the file
  dreamc --tokens -E [file]  display the tokens after preprocessing
  dreamc --std=STD        compile for a standard: c99 or c11 (the default)
  dreamc -I dir           search dir for #include files, as many times as needed
                          (-Idir works too). There is no built-in search path.
  dreamc --help           show this message
`

// Standard is the revision of C the compiler takes the file to be written in.
// C11 is the default, and C99 is there for code that must stay within it.
Standard :: enum {
	C99,
	C11,
}

Mode :: enum {
	Compile,
	Check,
	Ast,
	Tokens,
	Preprocess,
	Help,
}

Options :: struct {
	mode:  Mode,
	// -S and --emit-asm: print the assembly instead of writing an executable.
	assembly: bool,
	// --emit-llvm: print the LLVM module instead of writing an executable. Only a
	// backend that has an intermediate form can do it.
	emit_llvm: bool,
	// -o: where the executable goes. Empty means a.out.
	output: string,
	// --target: which backend to use. Empty means DEFAULT_TARGET.
	target: string,
	// --std: the standard to compile for. C11 unless --std=c99 says otherwise.
	standard: Standard,
	// --check: run the type checker. It changes what --ast prints, which is
	// then the tree after checking.
	check: bool,
	preprocess: bool, // -E: work on the preprocessed text (Tokens and Preprocess)
	files: []string, // allocated with the temp allocator
	include_dirs: []string, // the -I and -isystem directories, in that order
	// --hosted: the program is hosted, so the C library it is linked against
	// brings the entry point and this compiler does not write one.
	hosted: bool,
	// -L: the directories a hosted program's C library and start files are looked
	// for in, in the order they were given.
	library_dirs: []string, // allocated with the temp allocator
	libraries:    [dynamic]string, // where the -L values are collected while parsing
}

// cli_parse reads the arguments after the program name. On a bad command line
// it returns the reason in `error`.
cli_parse :: proc(args: []string) -> (options: Options, error: string) {
	// C11 is the standard unless --std says otherwise.
	options.standard = .C11
	files := make([dynamic]string, context.temp_allocator)
	dirs := make([dynamic]string, context.temp_allocator)
	system_dirs := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		is_file, arg_error := cli_argument(&options, args, &i, &dirs, &system_dirs)
		if arg_error != "" {
			return {}, arg_error
		}
		if is_file {
			// The files are the arguments that are not options, in order.
			append(&files, args[i])
		}
	}
	options.files = files[:]
	options.library_dirs = options.libraries[:]
	// A header is looked for in the -I directories first and in the -isystem ones
	// after them, so one list in that order is all the search needs (6.10.2).
	options.include_dirs = make([]string, len(dirs) + len(system_dirs), context.temp_allocator)
	copy(options.include_dirs, dirs[:])
	copy(options.include_dirs[len(dirs):], system_dirs[:])
	if options.preprocess && options.mode == .Compile {
		options.mode = .Preprocess
	}
	if check_error := cli_check(&options); check_error != "" {
		return {}, check_error
	}
	return options, ""
}

// cli_argument reads the argument at args[index] and moves the index past
// whatever the argument takes with it. It returns whether the argument was a
// file name, and what was wrong with it when something was.
cli_argument :: proc(options: ^Options, args: []string, index: ^int, dirs, system_dirs: ^[dynamic]string) -> (is_file: bool, error: string) {
	arg := args[index^]
	if handled, problem := cli_directory_argument(arg, args, index, dirs, system_dirs); handled {
		return false, problem
	}
	if handled, problem := cli_library_argument(arg, args, index, &options.libraries); handled {
		return false, problem
	}
	if handled, problem := cli_setting_argument(options, arg, args, index); handled {
		return false, problem
	}
	if len(arg) > 1 && arg[0] == '-' {
		return false, cli_option(options, arg)
	}
	return true, ""
}

// cli_directory_argument takes the options that name a directory to search for
// headers: -I and -isystem, each with its value beside it or attached to it.
@(private = "file")
cli_directory_argument :: proc(arg: string, args: []string, index: ^int, dirs, system_dirs: ^[dynamic]string) -> (handled: bool, error: string) {
	if arg == "-I" {
		directory, value_error := cli_value(args, index, "-I needs a directory")
		if value_error != "" {
			return true, value_error
		}
		append(dirs, directory)
		return true, ""
	}
	if len(arg) > 2 && arg[:2] == "-I" {
		append(dirs, arg[2:])
		return true, ""
	}
	// -isystem names a directory of headers the implementation provides: it is
	// searched after the -I ones.
	if arg == "-isystem" {
		directory, value_error := cli_value(args, index, "-isystem needs a directory")
		if value_error != "" {
			return true, value_error
		}
		append(system_dirs, directory)
		return true, ""
	}
	if len(arg) > len("-isystem") && arg[:len("-isystem")] == "-isystem" {
		append(system_dirs, arg[len("-isystem"):])
		return true, ""
	}
	return false, ""
}

// cli_library_argument takes -L, the directory a hosted program's C library and
// start files are looked for in. It is read apart from the header directories
// because it names something to link against and not something to include.
@(private = "file")
cli_library_argument :: proc(arg: string, args: []string, index: ^int, libraries: ^[dynamic]string) -> (handled: bool, error: string) {
	if arg == "-L" {
		directory, value_error := cli_value(args, index, "-L needs a directory")
		if value_error != "" {
			return true, value_error
		}
		append(libraries, directory)
		return true, ""
	}
	if len(arg) > 2 && arg[:2] == "-L" {
		append(libraries, arg[2:])
		return true, ""
	}
	return false, ""
}

// cli_setting_argument takes the options that set one thing about a run: where the
// output goes, which target it is for and which standard it is written in.
@(private = "file")
cli_setting_argument :: proc(options: ^Options, arg: string, args: []string, index: ^int) -> (handled: bool, error: string) {
	if arg == "-o" {
		output, value_error := cli_value(args, index, "-o needs a file name")
		if value_error != "" {
			return true, value_error
		}
		options.output = output
		return true, ""
	}
	if arg == "--hosted" {
		options.hosted = true
		return true, ""
	}
	if arg == "--target" {
		target, value_error := cli_value(args, index, "--target needs a target name")
		if value_error != "" {
			return true, value_error
		}
		options.target = target
		return true, ""
	}
	if len(arg) > len("--std=") && arg[:len("--std=")] == "--std=" {
		standard, standard_error := cli_standard(arg[len("--std="):])
		if standard_error != "" {
			return true, standard_error
		}
		options.standard = standard
		return true, ""
	}
	return false, ""
}

// cli_standard reads the name of a standard.
cli_standard :: proc(name: string) -> (standard: Standard, error: string) {
	switch name {
	case "c99":
		return .C99, ""
	case "c11":
		return .C11, ""
	}
	return .C11, "--std takes c99 or c11"
}

// cli_value is the value an option takes from the argument after it.
cli_value :: proc(args: []string, index: ^int, missing: string) -> (value: string, error: string) {
	index^ += 1
	if index^ >= len(args) {
		return "", missing
	}
	return args[index^], ""
}

// cli_option reads one option that takes no value.
cli_option :: proc(options: ^Options, arg: string) -> string {
	switch arg {
	case "-S", "--emit-asm":
		// --emit-asm is -S under the name that says what it does: the assembly of
		// the program, printed and nothing else.
		options.assembly = true
	case "--emit-llvm":
		options.emit_llvm = true
	case "--tokens":
		if options.mode != .Compile {
			return "--tokens can only be given once"
		}
		options.mode = .Tokens
	case "--check":
		if options.check {
			return "--check can only be given once"
		}
		options.check = true
		if options.mode == .Compile {
			options.mode = .Check
		}
	case "-E":
		if options.preprocess {
			return "-E can only be given once"
		}
		options.preprocess = true
	case "--ast":
		if options.mode == .Ast {
			return "--ast can only be given once"
		}
		if options.mode != .Compile && options.mode != .Check {
			return "--ast cannot be combined with another mode"
		}
		options.mode = .Ast
	case "--help", "-h":
		options.mode = .Help
	case:
		return "unknown option"
	}
	return ""
}

// cli_check reports what is wrong with the command line as a whole.
cli_check :: proc(options: ^Options) -> string {
	#partial switch options.mode {
	case .Compile:
		if len(options.files) == 0 {
			return "no input files"
		}
		if options.assembly && options.emit_llvm {
			return "-S and --emit-llvm print different things, give one of them"
		}
		// One -o holds one file's text, so a guess about which file it is would be
		// a wrong one.
		if options.output != "" && len(options.files) > 1 && (options.assembly || options.emit_llvm) {
			return "-o takes one input file with -S or --emit-llvm"
		}
	case .Check, .Ast, .Tokens, .Preprocess:
		if len(options.files) != 1 {
			return cli_one_file_message(options.mode)
		}
	case .Help:
	}
	return ""
}

cli_one_file_message :: proc(mode: Mode) -> string {
	#partial switch mode {
	case .Check:
		return "--check takes exactly one file"
	case .Ast:
		return "--ast takes exactly one file"
	case .Tokens:
		return "--tokens takes exactly one file"
	case .Preprocess:
		return "-E takes exactly one file"
	}
	return "no input files"
}
