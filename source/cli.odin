package main

// Command line of the compiler:
//
//   dreamc [file]           compile the file into an executable, a.out
//   dreamc -S [file]        print the assembly of the file
//   dreamc -o out [file]    write the executable to out
//   dreamc --target t [file]  build for the target t (see --target list)
//   dreamc -E [file]        print the file after preprocessing
//   dreamc --check [file]   check the file and print what is wrong with it
//   dreamc --ast [file]     print the abstract syntax tree of the file, as JSON
//   dreamc --ast --check [file]  the same tree, after type checking
//   dreamc --tokens [file]  print every token of the file
//   dreamc --tokens -E [file]  print every token after preprocessing
//   dreamc -I dir ...       also search dir for #include files (-Idir works too)
//   dreamc --help           print this usage

USAGE :: `usage:
  dreamc [file]           compile the file into a.out
  dreamc -S [file]        print the assembly of the file
  dreamc -o out [file]    write the executable to out
  dreamc --target NAME    build for a target (the list is in --help, below)
  dreamc -E [file]        print the file after preprocessing
  dreamc --check [file]   check the file, print the errors and warnings
  dreamc --ast [file]     display the abstract syntax tree of the file, as JSON
  dreamc --ast --check [file]  the same tree, after type checking
  dreamc --tokens [file]  display all the tokens of the file
  dreamc --tokens -E [file]  display the tokens after preprocessing
  dreamc -I dir           search dir for #include files, as many times as needed
                          (-Idir works too). There is no built-in search path.
  dreamc --help           show this message
`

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
	// -S: print the assembly instead of writing an executable.
	assembly: bool,
	// -o: where the executable goes. Empty means a.out.
	output: string,
	// --target: which backend to use. Empty means DEFAULT_TARGET.
	target: string,
	// --check: run the type checker. It changes what --ast prints, which is
	// then the tree after checking.
	check: bool,
	preprocess: bool, // -E: work on the preprocessed text (Tokens and Preprocess)
	files: []string, // allocated with the temp allocator
	include_dirs: []string, // the -I directories, in order, temp allocator
}

// cli_parse reads the arguments after the program name. On a bad command line
// it returns the reason in `error`.
cli_parse :: proc(args: []string) -> (options: Options, error: string) {
	files := make([dynamic]string, context.temp_allocator)
	dirs := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		if arg == "-I" {
			i += 1
			if i >= len(args) {
				return {}, "-I needs a directory"
			}
			append(&dirs, args[i])
		} else if len(arg) > 2 && arg[:2] == "-I" {
			append(&dirs, arg[2:])
		} else if arg == "-o" {
			i += 1
			if i >= len(args) {
				return {}, "-o needs a file name"
			}
			options.output = args[i]
		} else if arg == "--target" {
			i += 1
			if i >= len(args) {
				return {}, "--target needs a target name"
			}
			options.target = args[i]
		} else if len(arg) > 1 && arg[0] == '-' {
			switch arg {
			case "--check":
				if options.check {
					return {}, "--check can only be given once"
				}
				options.check = true
				if options.mode == .Compile {
					options.mode = .Check
				}
			case "--ast":
				if options.mode == .Ast {
					return {}, "--ast can only be given once"
				}
				if options.mode != .Compile && options.mode != .Check {
					return {}, "--ast cannot be combined with another mode"
				}
				options.mode = .Ast
			case "--tokens":
				if options.mode != .Compile {
					return {}, "--tokens can only be given once"
				}
				options.mode = .Tokens
			case "-E":
				if options.preprocess {
					return {}, "-E can only be given once"
				}
				options.preprocess = true
			case "-S":
				options.assembly = true
			case "--help", "-h":
				return Options{mode = .Help}, ""
			case:
				return {}, "unknown option"
			}
		} else {
			// The files are the arguments that are not options, in order.
			append(&files, arg)
		}
	}
	options.files = files[:]
	options.include_dirs = dirs[:]
	if options.preprocess && options.mode == .Compile {
		options.mode = .Preprocess
	}

	switch options.mode {
	case .Compile:
		if len(options.files) == 0 {
			return {}, "no input files"
		}
	case .Check:
		if len(options.files) != 1 {
			return {}, "--check takes exactly one file"
		}
	case .Ast:
		if len(options.files) != 1 {
			return {}, "--ast takes exactly one file"
		}
	case .Tokens:
		if len(options.files) != 1 {
			return {}, "--tokens takes exactly one file"
		}
	case .Preprocess:
		if len(options.files) != 1 {
			return {}, "-E takes exactly one file"
		}
	case .Help:
	}
	return options, ""
}
