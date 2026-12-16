package main

import "core:strings"

// Command line of the compiler. Every option it takes is one entry of the OPTIONS
// table below: the parser looks the arguments up there, and the help text is
// written from the same table, so an option cannot be taken and left undescribed.
//
//   dreamc [file...]              compile the files into a.out
//   dreamc --ast --check [file]   the tree after type checking, as JSON
//   dreamc --tokens -E [file]     the tokens after preprocessing
//   dreamc -S -o out.s [file]     the assembly of one file, written to out.s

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
	mode: Mode,
	// -S and --emit-asm: print the assembly instead of writing an executable.
	assembly: bool,
	// --emit-llvm: print the LLVM module instead of writing an executable. Only a
	// backend that has an intermediate form can do it.
	emit_llvm: bool,
	// -o: where the output goes. Empty means a.out, or the output itself for -S and
	// --emit-llvm.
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
	// -D and -U: the macros the command line defines and undefines, in the order
	// they were given, applied before the file is preprocessed (6.10.8).
	macros: [dynamic]MacroOption,
	// The values of the options that name a directory, collected while parsing in
	// the order they were given, and turned into the three fields above when
	// parsing ends.
	dirs:        [dynamic]string, // the -I values
	system_dirs: [dynamic]string, // the -isystem values
	libraries:   [dynamic]string, // the -L values
}

// MacroOption is one -D or -U of the command line: a macro the file is compiled
// with, or one it is compiled without.
MacroOption :: struct {
	name:     string,
	value:    string,
	undefine: bool,
}

// Value is how an option takes its value: as the argument after it, attached to
// it, both ways, or not at all.
Value :: enum {
	None,
	Next,
	Attached,
	Next_Or_Attached,
}

// Option is one thing the command line takes.
Option :: struct {
	// names is every spelling the option answers to. The first one is the one the
	// help shows, and all of them are described.
	names: []string,
	value: Value,
	// metavar is what the help calls the value: FILE, DIR, STD.
	metavar: string,
	// missing is what a value that is not there is reported with.
	missing: string,
	// about is what the help says the option does.
	about: string,
	// apply does what the option says, and returns what is wrong with it, if
	// anything.
	apply: proc(options: ^Options, value: string) -> string,
}

// OPTIONS is the table of the command line, in the order the help lists it.
OPTIONS := [?]Option{
	{
		names = {"-S", "--emit-asm"},
		about = "print the assembly of the file, and write nothing else",
		apply = option_assembly,
	},
	{
		names = {"--emit-llvm"},
		about = "print the LLVM module of the file, which needs --target llvm",
		apply = option_emit_llvm,
	},
	{
		names = {"-D"},
		value = .Next_Or_Attached,
		metavar = "NAME=VALUE",
		missing = "-D needs a name",
		about = "define NAME as VALUE (1 when there is no value), as if the file began with #define (-DNAME works too)",
		apply = option_define,
	},
	{
		names = {"-U"},
		value = .Next_Or_Attached,
		metavar = "NAME",
		missing = "-U needs a name",
		about = "undefine NAME, as if the file began with #undef (-UNAME works too)",
		apply = option_undefine,
	},
	{
		names = {"-o"},
		value = .Next,
		metavar = "FILE",
		missing = "-o needs a file name",
		about = "write the output to FILE: the executable, or the text of -S and --emit-llvm",
		apply = option_output,
	},
	{
		names = {"-E"},
		about = "work on the preprocessed text, which is what is printed",
		apply = option_preprocess,
	},
	{
		names = {"--check"},
		about = "check the file, and print the errors and warnings",
		apply = option_check,
	},
	{
		names = {"--ast"},
		about = "print the abstract syntax tree of the file, as JSON",
		apply = option_ast,
	},
	{
		names = {"--tokens"},
		about = "print every token of the file",
		apply = option_tokens,
	},
	{
		names = {"--std="},
		value = .Attached,
		metavar = "STD",
		about = "compile for a standard: c99 or c11 (c11 unless this says otherwise)",
		apply = option_standard,
	},
	{
		names = {"-I"},
		value = .Next_Or_Attached,
		metavar = "DIR",
		missing = "-I needs a directory",
		about = "search DIR for #include files before the system ones (-IDIR works too); there is no built-in search path",
		apply = option_include_dir,
	},
	{
		names = {"-isystem"},
		value = .Next_Or_Attached,
		metavar = "DIR",
		missing = "-isystem needs a directory",
		about = "search DIR for #include files after the -I ones (-isystemDIR works too)",
		apply = option_system_include_dir,
	},
	{
		names = {"--target"},
		value = .Next,
		metavar = "NAME",
		missing = "--target needs a target name",
		about = "build for a target: llvm or x86_64-linux",
		apply = option_target,
	},
	{
		names = {"--hosted"},
		about = "the program is hosted, so the C library it is linked against brings the entry point",
		apply = option_hosted,
	},
	{
		names = {"-L"},
		value = .Next_Or_Attached,
		metavar = "DIR",
		missing = "-L needs a directory",
		about = "look in DIR for the C library and start files of a hosted program (-LDIR works too)",
		apply = option_library_dir,
	},
	{
		names = {"--help", "-h"},
		about = "print this message",
		apply = option_help,
	},
}

// USAGE_SYNOPSIS is what the help says before the options: the shapes of a command
// line that are worth seeing whole.
USAGE_SYNOPSIS :: `usage:
  dreamc [file...]              compile the files into a.out
  dreamc --ast --check [file]   the tree after type checking, as JSON
  dreamc --tokens -E [file]     the tokens after preprocessing
  dreamc -S -o out.s [file]     the assembly of one file, written to out.s
`

// USAGE_NOTES is what the help says after the options: the rules about the files
// rather than about one option.
USAGE_NOTES :: `notes:
  an argument that ends in .o is linked rather than compiled, which is how a
  program is joined to a library or to the objects of another language
`

// usage_text is the help message: the synopsis, one line per option of the table,
// and the notes. It is written from OPTIONS, so an option is described as soon as
// it is in the table.
usage_text :: proc(allocator := context.allocator) -> string {
	out := strings.builder_make(allocator)
	defer strings.builder_destroy(&out)
	strings.write_string(&out, USAGE_SYNOPSIS)
	strings.write_string(&out, "options:\n")
	width := 0
	for &option in OPTIONS {
		names := option_names(&option)
		if len(names) > width {
			width = len(names)
		}
		delete(names)
	}
	for &option in OPTIONS {
		names := option_names(&option)
		defer delete(names)
		strings.write_string(&out, "  ")
		strings.write_string(&out, names)
		// The descriptions start in one column, two spaces after the longest name.
		for pad := width - len(names) + 2; pad > 0; pad -= 1 {
			strings.write_byte(&out, ' ')
		}
		strings.write_string(&out, option.about)
		strings.write_byte(&out, '\n')
	}
	strings.write_string(&out, USAGE_NOTES)
	// The builder goes away with this proc, so the text is copied out of it.
	return strings.clone(strings.to_string(out), allocator)
}

// option_names is how the help writes an option and the value it takes: -o FILE,
// --std=STD, -S.
option_names :: proc(option: ^Option, allocator := context.allocator) -> string {
	names := strings.builder_make(allocator)
	defer strings.builder_destroy(&names)
	for name, i in option.names {
		if i > 0 {
			strings.write_string(&names, ", ")
		}
		strings.write_string(&names, name)
	}
	switch option.value {
	case .None:
	case .Next, .Next_Or_Attached:
		strings.write_string(&names, " ")
		strings.write_string(&names, option.metavar)
	case .Attached:
		strings.write_string(&names, option.metavar)
	}
	// The builder goes away with this proc, so the names are copied out of it.
	return strings.clone(strings.to_string(names), allocator)
}

// cli_parse reads the arguments after the program name. On a bad command line
// it returns the reason in `error`.
cli_parse :: proc(args: []string) -> (options: Options, error: string) {
	// C11 is the standard unless --std says otherwise.
	options.standard = .C11
	options.macros = make([dynamic]MacroOption, context.temp_allocator)
	options.dirs = make([dynamic]string, context.temp_allocator)
	options.system_dirs = make([dynamic]string, context.temp_allocator)
	options.libraries = make([dynamic]string, context.temp_allocator)
	files := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		option, value, found, match_error := cli_match(args, &i)
		if match_error != "" {
			return {}, match_error
		}
		if !found {
			// The files are the arguments that are not options, in order.
			arg := args[i]
			if len(arg) > 1 && arg[0] == '-' {
				return {}, "unknown option"
			}
			append(&files, arg)
			continue
		}
		if apply_error := option.apply(&options, value); apply_error != "" {
			return {}, apply_error
		}
	}
	options.files = files[:]
	options.library_dirs = options.libraries[:]
	// A header is looked for in the -I directories first and in the -isystem ones
	// after them, so one list in that order is all the search needs (6.10.2).
	options.include_dirs = make([]string, len(options.dirs) + len(options.system_dirs), context.temp_allocator)
	copy(options.include_dirs, options.dirs[:])
	copy(options.include_dirs[len(options.dirs):], options.system_dirs[:])
	if options.preprocess && options.mode == .Compile {
		options.mode = .Preprocess
	}
	if check_error := cli_check(&options); check_error != "" {
		return {}, check_error
	}
	return options, ""
}

// cli_match finds the option the argument at args[index] is, and the value it
// takes, which moves the index past the argument that holds it. It says whether
// the argument is an option at all.
@(private = "file")
cli_match :: proc(args: []string, index: ^int) -> (option: ^Option, value: string, found: bool, error: string) {
	arg := args[index^]
	for &entry in OPTIONS {
		for name in entry.names {
			if arg == name {
				if entry.value == .None {
					return &entry, "", true, ""
				}
				taken, value_error := cli_value(args, index, entry.missing)
				return &entry, taken, true, value_error
			}
			// A value can also be written attached to its option: -Idir, --std=c99.
			if entry.value == .Attached || entry.value == .Next_Or_Attached {
				if len(arg) > len(name) && arg[:len(name)] == name {
					return &entry, arg[len(name):], true, ""
				}
			}
		}
	}
	return nil, "", false, ""
}

// cli_value is the value an option takes from the argument after it.
cli_value :: proc(args: []string, index: ^int, missing: string) -> (value: string, error: string) {
	index^ += 1
	if index^ >= len(args) {
		return "", missing
	}
	return args[index^], ""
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

// option_assembly is -S and --emit-asm: the assembly of the program, printed and
// nothing else.
option_assembly :: proc(options: ^Options, _: string) -> string {
	options.assembly = true
	return ""
}

// option_emit_llvm is --emit-llvm: the module of the program, printed and nothing
// else.
option_emit_llvm :: proc(options: ^Options, _: string) -> string {
	options.emit_llvm = true
	return ""
}

// option_define is -D: a macro the file is compiled with. The name ends at the '='
// when there is one, and a name with no value is defined as 1, which is what gcc
// does with -DNAME (6.10.8).
option_define :: proc(options: ^Options, value: string) -> string {
	if value == "" || !is_macro_name(value[:macro_name_end(value)]) {
		return "-D needs a name"
	}
	at := macro_name_end(value)
	defined := value
	if at < len(value) {
		defined = value[:at]
		append(&options.macros, MacroOption{name = defined, value = value[at + 1:]})
		return ""
	}
	append(&options.macros, MacroOption{name = defined, value = "1"})
	return ""
}

// option_undefine is -U.
option_undefine :: proc(options: ^Options, value: string) -> string {
	if value == "" || !is_macro_name(value) {
		return "-U needs a name"
	}
	append(&options.macros, MacroOption{name = value, undefine = true})
	return ""
}

// macro_name_end is where the name of a -D value ends: at the '=' when there is one.
@(private = "file")
macro_name_end :: proc(value: string) -> int {
	for i := 0; i < len(value); i += 1 {
		if value[i] == '=' {
			return i
		}
	}
	return len(value)
}

// is_macro_name says whether a string is one identifier, which is what a macro name
// has to be (6.10.8).
@(private = "file")
is_macro_name :: proc(name: string) -> bool {
	if name == "" {
		return false
	}
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		letter := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
		if i == 0 && !letter {
			return false
		}
		if !letter && !(c >= '0' && c <= '9') {
			return false
		}
	}
	return true
}

// option_output is -o.
option_output :: proc(options: ^Options, value: string) -> string {
	options.output = value
	return ""
}

// option_preprocess is -E.
option_preprocess :: proc(options: ^Options, _: string) -> string {
	if options.preprocess {
		return "-E can only be given once"
	}
	options.preprocess = true
	return ""
}

// option_check is --check.
option_check :: proc(options: ^Options, _: string) -> string {
	if options.check {
		return "--check can only be given once"
	}
	options.check = true
	if options.mode == .Compile {
		options.mode = .Check
	}
	return ""
}

// option_ast is --ast.
option_ast :: proc(options: ^Options, _: string) -> string {
	if options.mode == .Ast {
		return "--ast can only be given once"
	}
	if options.mode != .Compile && options.mode != .Check {
		return "--ast cannot be combined with another mode"
	}
	options.mode = .Ast
	return ""
}

// option_tokens is --tokens.
option_tokens :: proc(options: ^Options, _: string) -> string {
	if options.mode != .Compile {
		return "--tokens can only be given once"
	}
	options.mode = .Tokens
	return ""
}

// option_standard is --std=.
option_standard :: proc(options: ^Options, value: string) -> string {
	standard, standard_error := cli_standard(value)
	if standard_error != "" {
		return standard_error
	}
	options.standard = standard
	return ""
}

// option_include_dir is -I.
option_include_dir :: proc(options: ^Options, value: string) -> string {
	append(&options.dirs, value)
	return ""
}

// option_system_include_dir is -isystem.
option_system_include_dir :: proc(options: ^Options, value: string) -> string {
	append(&options.system_dirs, value)
	return ""
}

// option_target is --target.
option_target :: proc(options: ^Options, value: string) -> string {
	options.target = value
	return ""
}

// option_hosted is --hosted.
option_hosted :: proc(options: ^Options, _: string) -> string {
	options.hosted = true
	return ""
}

// option_library_dir is -L.
option_library_dir :: proc(options: ^Options, value: string) -> string {
	append(&options.libraries, value)
	return ""
}

// option_help is --help and -h.
option_help :: proc(options: ^Options, _: string) -> string {
	options.mode = .Help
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
