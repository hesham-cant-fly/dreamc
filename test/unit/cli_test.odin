package unit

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
