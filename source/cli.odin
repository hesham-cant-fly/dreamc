package main

// Command line of the compiler:
//
//   dreamc [file]...        compile the files (not implemented yet)
//   dreamc --tokens [file]  print every token of the file
//   dreamc --help           print this usage

USAGE :: `usage:
  dreamc [file]...        compile the files (not implemented yet)
  dreamc --tokens [file]  display all the tokens of the file
  dreamc --help           show this message
`

Mode :: enum {
	Compile,
	Tokens,
	Help,
}

Options :: struct {
	mode:  Mode,
	files: []string, // allocated with the temp allocator
}

// cli_parse reads the arguments after the program name. On a bad command line
// it returns the reason in `error`.
cli_parse :: proc(args: []string) -> (options: Options, error: string) {
	files := make([dynamic]string, context.temp_allocator)
	for arg in args {
		if len(arg) > 1 && arg[0] == '-' {
			switch arg {
			case "--tokens":
				if options.mode != .Compile {
					return {}, "--tokens can only be given once"
				}
				options.mode = .Tokens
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

	switch options.mode {
	case .Compile:
		if len(options.files) == 0 {
			return {}, "no input files"
		}
	case .Tokens:
		if len(options.files) != 1 {
			return {}, "--tokens takes exactly one file"
		}
	case .Help:
	}
	return options, ""
}
