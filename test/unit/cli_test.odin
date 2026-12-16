package unit

import "core:os"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

@(test)
test_cli_compile_files :: proc(t: ^testing.T) {
	options, error := dreamc.cli_parse({"a.c", "b.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Compile)
	testing.expect_value(t, len(options.files), 2)
	testing.expect_value(t, options.files[1], "b.c")
}

@(test)
test_cli_tokens :: proc(t: ^testing.T) {
	options, error := dreamc.cli_parse({"--tokens", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Tokens)
	testing.expect_value(t, options.files[0], "a.c")

	// The option can come after the file.
	options, error = dreamc.cli_parse({"a.c", "--tokens"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Tokens)
}

@(test)
test_cli_errors :: proc(t: ^testing.T) {
	_, error := dreamc.cli_parse({})
	testing.expect_value(t, error, "no input files")
	_, error = dreamc.cli_parse({"--tokens"})
	testing.expect_value(t, error, "--tokens takes exactly one file")
	_, error = dreamc.cli_parse({"--tokens", "a.c", "b.c"})
	testing.expect_value(t, error, "--tokens takes exactly one file")
	_, error = dreamc.cli_parse({"--bogus", "a.c"})
	testing.expect_value(t, error, "unknown option")
	_, error = dreamc.cli_parse({"--tokens", "--tokens", "a.c"})
	testing.expect_value(t, error, "--tokens can only be given once")
}

@(test)
test_cli_help :: proc(t: ^testing.T) {
	options, error := dreamc.cli_parse({"--help"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Help)
}

@(test)
test_cli_preprocess :: proc(t: ^testing.T) {
	options, error := dreamc.cli_parse({"-E", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Preprocess)
	testing.expect_value(t, options.preprocess, true)
	testing.expect_value(t, options.files[0], "a.c")

	// --tokens -E dumps the tokens after preprocessing, in either order.
	options, error = dreamc.cli_parse({"--tokens", "-E", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Tokens)
	testing.expect_value(t, options.preprocess, true)
	options, error = dreamc.cli_parse({"-E", "a.c", "--tokens"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.mode, dreamc.Mode.Tokens)
	testing.expect_value(t, options.preprocess, true)

	options, error = dreamc.cli_parse({"--tokens", "a.c"})
	testing.expect_value(t, options.preprocess, false)

	_, error = dreamc.cli_parse({"-E"})
	testing.expect_value(t, error, "-E takes exactly one file")
	_, error = dreamc.cli_parse({"-E", "a.c", "b.c"})
	testing.expect_value(t, error, "-E takes exactly one file")
	_, error = dreamc.cli_parse({"-E", "-E", "a.c"})
	testing.expect_value(t, error, "-E can only be given once")
}

@(test)
test_cli_include_dirs :: proc(t: ^testing.T) {
	options, error := dreamc.cli_parse({"-I", "one", "-Itwo", "a.c", "-I", "three/x"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, len(options.include_dirs), 3)
	testing.expect_value(t, options.include_dirs[0], "one")
	testing.expect_value(t, options.include_dirs[1], "two")
	testing.expect_value(t, options.include_dirs[2], "three/x")
	testing.expect_value(t, len(options.files), 1)
	testing.expect_value(t, options.files[0], "a.c")

	_, error = dreamc.cli_parse({"a.c", "-I"})
	testing.expect_value(t, error, "-I needs a directory")
}

@(test)
test_cli_system_include_dirs :: proc(t: ^testing.T) {
	// A system directory is searched after the -I ones, whatever order they were
	// given in.
	options, error := dreamc.cli_parse({"-isystem", "sys", "-I", "mine", "-isystemsys2", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, len(options.include_dirs), 3)
	testing.expect_value(t, options.include_dirs[0], "mine")
	testing.expect_value(t, options.include_dirs[1], "sys")
	testing.expect_value(t, options.include_dirs[2], "sys2")

	_, error = dreamc.cli_parse({"a.c", "-isystem"})
	testing.expect_value(t, error, "-isystem needs a directory")
	options, error = dreamc.cli_parse({"a.c"})
	testing.expect_value(t, len(options.include_dirs), 0)
}

@(test)
test_cli_emit_flags :: proc(t: ^testing.T) {
	// --emit-asm is -S under the name that says what it does, so it sets the same
	// thing and prints the same text.
	options, error := dreamc.cli_parse({"--emit-asm", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect(t, options.assembly)
	options, error = dreamc.cli_parse({"-S", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect(t, options.assembly)
	testing.expect(t, !options.emit_llvm)

	options, error = dreamc.cli_parse({"--emit-llvm", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect(t, options.emit_llvm)
	testing.expect(t, !options.assembly)

	// The two print different things, so asking for both is a mistake.
	_, error = dreamc.cli_parse({"-S", "--emit-llvm", "a.c"})
	testing.expect_value(t, error, "-S and --emit-llvm print different things, give one of them")
}

@(test)
test_cli_emit_output_file :: proc(t: ^testing.T) {
	// -o names the file the text goes to, which holds one file's text.
	options, error := dreamc.cli_parse({"-S", "-o", "out.s", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.output, "out.s")
	testing.expect(t, options.assembly)

	options, error = dreamc.cli_parse({"--emit-llvm", "-o", "out.ll", "a.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.output, "out.ll")
	testing.expect(t, options.emit_llvm)

	// Two files and one -o would mean guessing which file the text belongs to.
	_, error = dreamc.cli_parse({"-S", "-o", "out.s", "a.c", "b.c"})
	testing.expect_value(t, error, "-o takes one input file with -S or --emit-llvm")
	_, error = dreamc.cli_parse({"--emit-llvm", "-o", "out.ll", "a.c", "b.c"})
	testing.expect_value(t, error, "-o takes one input file with -S or --emit-llvm")

	// Without one of the two, -o names the executable, and many files are what a
	// link needs.
	options, error = dreamc.cli_parse({"-o", "prog", "a.c", "b.c"})
	testing.expect_value(t, error, "")
	testing.expect_value(t, options.output, "prog")
	testing.expect(t, !options.assembly)
	testing.expect(t, !options.emit_llvm)
}

// The help is written from the table of options, so this test fails when an option
// is added to the parser and left undescribed.
@(test)
test_cli_help_covers_the_parser :: proc(t: ^testing.T) {
	help := dreamc.usage_text()
	defer delete(help)
	for option in dreamc.OPTIONS {
		testing.expectf(t, len(option.about) > 0, "%s has no description", option.names[0])
		for name in option.names {
			testing.expectf(t, strings.contains(help, name), "the help does not mention %s", name)
		}
	}
	// The parser is written by hand around the table, so the source is read as well:
	// a flag written into it that the table does not know would be taken and never
	// described.
	source, read_error := os.read_entire_file("source/cli.odin", context.temp_allocator)
	testing.expect(t, read_error == nil, "the test runs from the root of the repository")
	flags := source_flag_literals(string(source))
	defer delete(flags)
	testing.expect(t, len(flags) > 0)
	for flag in flags {
		testing.expectf(t, strings.contains(help, flag), "the parser takes %s and the help does not say so", flag)
	}
}

// source_flag_literals is every string literal in a source file that is a flag and
// nothing else: -S, --target, --std=.
source_flag_literals :: proc(source: string) -> (flags: [dynamic]string) {
	in_string := false
	start := 0
	for i := 0; i < len(source); i += 1 {
		if source[i] != '"' || (i > 0 && source[i - 1] == '\\') {
			continue
		}
		if in_string {
			literal := source[start:i]
			if is_flag_name(literal) {
				append(&flags, literal)
			}
		} else {
			start = i + 1
		}
		in_string = !in_string
	}
	return
}

// is_flag_name reports whether a string is one flag and nothing else.
is_flag_name :: proc(text: string) -> bool {
	if len(text) < 2 || text[0] != '-' {
		return false
	}
	name := text[1:]
	if name[0] == '-' {
		name = name[1:]
	}
	if len(name) == 0 || !is_name_start(name[0]) {
		return false
	}
	for i := 0; i < len(name); i += 1 {
		c := name[i]
		if !is_name_start(c) && !(c >= '0' && c <= '9') && c != '-' && c != '.' && c != '=' {
			return false
		}
	}
	return true
}

// is_name_start reports whether a byte can start or continue a flag name.
is_name_start :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

// Every option of the table is one the parser takes, so the help cannot describe
// something that is gone.
@(test)
test_cli_parser_takes_every_option :: proc(t: ^testing.T) {
	for &option in dreamc.OPTIONS {
		for name in option.names {
			args := make([dynamic]string, context.temp_allocator)
			switch option.value {
			case .None:
				append(&args, name)
			case .Next, .Next_Or_Attached:
				append(&args, name)
				append(&args, "value")
			case .Attached:
				append(&args, strings.concatenate({name, "value"}, context.temp_allocator))
			}
			append(&args, "a.c")
			_, error := dreamc.cli_parse(args[:])
			testing.expectf(t, error != "unknown option", "the parser does not take %s", name)
		}
	}
}
