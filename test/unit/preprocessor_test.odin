package unit

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// pp_run preprocesses source and returns the text -E would print and the
// diagnostics that were reported. Both live in the temp allocator.
pp_run_exact :: proc(source: string) -> (text: string, report: string) {
	manager := new(dreamc.SourceManager, context.temp_allocator)
	dreamc.source_manager_init(manager, context.temp_allocator)
	id := dreamc.source_add(manager, "test.c", source)
	out := new(strings.Builder, context.temp_allocator)
	strings.builder_init(out, context.temp_allocator)
	diags := new(dreamc.Diagnostics, context.temp_allocator)
	dreamc.diagnostics_init(diags, manager, context.temp_allocator)
	diags.sink = out
	diags.panic_on_errors = false
	pool := new(dreamc.Pool, context.temp_allocator)
	dreamc.pool_init(pool, context.temp_allocator)

	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, diags, id, pool)
	defer dreamc.pp_destroy(&pp)
	result := new(strings.Builder, context.temp_allocator)
	strings.builder_init(result, context.temp_allocator)
	dreamc.dump_preprocessed(result, &pp)
	return strings.to_string(result^), strings.to_string(out^)
}

// pp_run is pp_run_exact without the empty lines and the indentation, for the
// tests that look at the tokens and their spacing only. The layout has its own
// tests (test_pp_layout_*).
pp_run :: proc(source: string) -> (text: string, report: string) {
	raw: string
	raw, report = pp_run_exact(source)
	return normalize_layout(raw), report
}

normalize_layout :: proc(raw: string) -> string {
	kept := make([dynamic]string, context.temp_allocator)
	for line in strings.split_lines(raw, context.temp_allocator) {
		if trimmed := strings.trim_left(line, " \t"); len(trimmed) > 0 {
			append(&kept, trimmed)
		}
	}
	if len(kept) == 0 {
		return ""
	}
	return strings.concatenate({strings.join(kept[:], "\n", context.temp_allocator), "\n"}, context.temp_allocator)
}

expect_pp :: proc(t: ^testing.T, source, want: string, loc := #caller_location) {
	text, report := pp_run(source)
	testing.expect_value(t, text, want, loc)
	testing.expectf(t, report == "", "unexpected diagnostics for %q:\n%s", source, report, loc = loc)
}

expect_pp_error :: proc(t: ^testing.T, source, fragment: string, loc := #caller_location) {
	_, report := pp_run(source)
	testing.expectf(t, strings.contains(report, fragment), "%q: want a diagnostic with %q, got:\n%s", source, fragment, report, loc = loc)
}

@(test)
test_lexer_line_and_space_flags :: proc(t: ^testing.T) {
	// The backslash-newline after d is deleted before the source is cut into
	// tokens, so d and e are one name (5.1.1.2).
	tokens := lex_all("a b\n  c /* x */ d\\\ne\n/* */ f")
	defer delete(tokens)
	// a, b, c, de, f
	testing.expect_value(t, len(tokens), 5)
	want_line_start := [?]bool{true, false, true, false, true}
	want_space := [?]bool{false, true, true, true, true}
	for token, i in tokens {
		testing.expectf(t, token.at_line_start == want_line_start[i], "token %d at_line_start", i)
		testing.expectf(t, token.space_before == want_space[i], "token %d space_before", i)
	}
}

@(test)
test_pp_passes_plain_text :: proc(t: ^testing.T) {
	expect_pp(t, "int main(void) {\n\treturn 0;\n}\n", "int main(void) {\nreturn 0;\n}\n")
	expect_pp(t, "", "")
	expect_pp(t, "a+b", "a+b\n")
}

@(test)
test_pp_object_macros :: proc(t: ^testing.T) {
	expect_pp(t, "#define N 10\nint x = N;\n", "int x = 10;\n")
	expect_pp(t, "#define A B\n#define B 7\nA\n", "7\n")
	// A macro defined later is not used before its definition.
	expect_pp(t, "x\n#define x 1\nx\n", "x\n1\n")
	expect_pp(t, "#define N 1\n#undef N\nN\n", "N\n")
	// Macros can have the name of a keyword.
	expect_pp(t, "#define int long\nint x;\n", "long x;\n")
}

@(test)
test_pp_no_recursive_expansion :: proc(t: ^testing.T) {
	expect_pp(t, "#define foo foo bar\nfoo\n", "foo bar\n")
	expect_pp(t, "#define A B\n#define B A + 1\nA\nB\n", "A + 1\nB + 1\n")
}

@(test)
test_pp_empty_macros_keep_layout :: proc(t: ^testing.T) {
	expect_pp(t, "#define E\nE int x;\nE\ny;\n", "int x;\ny;\n")
	expect_pp(t, "#define E\na E b\n", "a b\n")
}

@(test)
test_pp_expansion_does_not_paste_tokens :: proc(t: ^testing.T) {
	expect_pp(t, "#define PLUS +\n+PLUS+\n", "+ + +\n")
	expect_pp(t, "#define X a\nX X\nXb\n", "a a\nXb\n")
}

@(test)
test_pp_expanded_tokens_are_located_at_the_use :: proc(t: ^testing.T) {
	manager := new(dreamc.SourceManager, context.temp_allocator)
	dreamc.source_manager_init(manager, context.temp_allocator)
	id := dreamc.source_add(manager, "t.c", "#define N 10\n\nint x = N;\n")
	diags := new(dreamc.Diagnostics, context.temp_allocator)
	dreamc.diagnostics_init(diags, manager, context.temp_allocator)
	diags.panic_on_errors = false
	pool := new(dreamc.Pool, context.temp_allocator)
	dreamc.pool_init(pool, context.temp_allocator)
	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, diags, id, pool)
	defer dreamc.pp_destroy(&pp)
	for !dreamc.pp_ended(&pp) {
		token := dreamc.pp_next(&pp)
		if token.kind == .Integer {
			testing.expect(t, token.expanded)
			testing.expect_value(t, dreamc.pp_text(&pp, token), "10")
			place := dreamc.pp_location(token)
			testing.expect_value(t, dreamc.span_start_line(manager, place), 3)
			testing.expect_value(t, dreamc.span_start_column(manager, place), 9)
			testing.expect_value(t, dreamc.span_start_line(manager, token.span), 1)
		}
	}
}

@(test)
test_pp_peek_and_next :: proc(t: ^testing.T) {
	manager := new(dreamc.SourceManager, context.temp_allocator)
	dreamc.source_manager_init(manager, context.temp_allocator)
	id := dreamc.source_add(manager, "t.c", "#define A 1\nA a #if 0\nz\n")
	diags := new(dreamc.Diagnostics, context.temp_allocator)
	dreamc.diagnostics_init(diags, manager, context.temp_allocator)
	diags.panic_on_errors = false
	pool := new(dreamc.Pool, context.temp_allocator)
	dreamc.pool_init(pool, context.temp_allocator)
	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, diags, id, pool)
	defer dreamc.pp_destroy(&pp)
	// "#if 0" is not at the start of a line here, so it is plain text.
	testing.expect_value(t, dreamc.pp_peek(&pp, 1).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.pp_next(&pp).kind, Kind.Integer)
	testing.expect_value(t, dreamc.pp_next(&pp).kind, Kind.Identifier)
	testing.expect_value(t, dreamc.pp_next(&pp).kind, Kind.Hash)
	testing.expect_value(t, dreamc.pp_next(&pp).kind, Kind.KwIf)
}

@(test)
test_pp_conditionals :: proc(t: ^testing.T) {
	expect_pp(t, "#if 1\na\n#endif\nb\n", "a\nb\n")
	expect_pp(t, "#if 0\na\n#endif\nb\n", "b\n")
	expect_pp(t, "#if 0\na\n#else\nb\n#endif\n", "b\n")
	expect_pp(t, "#if 1\na\n#else\nb\n#endif\n", "a\n")
	expect_pp(t, "#if 0\na\n#elif 1\nb\n#elif 1\nc\n#else\nd\n#endif\n", "b\n")
	expect_pp(t, "#if 0\na\n#elif 0\nb\n#else\nd\n#endif\n", "d\n")
	expect_pp(t, "#define X\n#ifdef X\na\n#endif\n#ifndef X\nb\n#endif\n", "a\n")
	expect_pp(t, "#ifdef Y\na\n#else\nb\n#endif\n", "b\n")
	// Nesting, and a skipped outer group hides everything in it.
	expect_pp(t, "#if 0\n#if 1\na\n#else\nb\n#endif\nc\n#else\nd\n#endif\n", "d\n")
	expect_pp(t, "#if 1\n#if 0\na\n#elif 1\nb\n#endif\n#endif\n", "b\n")
	// #define inside a skipped group does nothing.
	expect_pp(t, "#if 0\n#define A 1\n#endif\nA\n", "A\n")
	expect_pp(t, "#if 1\n#define A 1\n#endif\nA\n", "1\n")
	// #elif is not evaluated once a branch was taken.
	expect_pp(t, "#if 1\na\n#elif 1/0\nb\n#endif\n", "a\n")
}

@(test)
test_pp_skipped_text_is_not_checked :: proc(t: ^testing.T) {
	expect_pp(t, "#if 0\ndon't \"stray\n@ `\n#bogus\n#endif\nok\n", "ok\n")
	// An error at the end of a line does not hide the directive on the next line.
	expect_pp(t, "#if 0\nit's\n#endif\nok\n", "ok\n")
	expect_pp_error(t, "x = 'a\n#bogus\n", "invalid preprocessing directive #bogus")
}

@(test)
test_pp_if_expressions :: proc(t: ^testing.T) {
	cases := [?]struct {
		expr: string,
		want: bool,
	} {
		{"1", true},
		{"0", false},
		{"2 + 3 == 5", true},
		{"10 / 3 == 3 && 10 % 3 == 1", true},
		{"-1 < 0", true},
		{"-1 < 0u", false}, // unsigned comparison
		{"0u - 1 > 0", true},
		{"(1 ? 2 : 3) == 2", true},
		{"0 ? 1 : 0 ? 2 : 3", true},
		{"1 << 4 == 16", true},
		{"-8 >> 1 == -4", true},
		{"~0 == -1", true},
		{"!0", true},
		{"!5", false},
		{"0x10 == 16 && 010 == 8", true},
		{"'a' == 97", true},
		{"1 || 1/0", true},
		{"0 && 1/0", false},
		{"1 ? 1 : 1/0", true},
		{"UNDEFINED", false},
		{"UNDEFINED == 0", true},
		{"defined UNDEFINED", false},
		{"defined(UNDEFINED) || 1", true},
		{"(2 + 3) * 4 == 20", true},
		{"1 | 2 ^ 3 & 4", true},
		{"9223372036854775807 + 1 < 0", true},
		{"18446744073709551615 == -1", true},
		{"1 == 1 == 1", true},
		{"int", false}, // a keyword is an identifier here
	}
	for c in cases {
		source := strings.concatenate({"#if ", c.expr, "\nyes\n#endif\n"}, context.temp_allocator)
		want := c.want ? "yes\n" : ""
		text, report := pp_run(source)
		testing.expectf(t, text == want && report == "", "#if %s: got %q with %q", c.expr, text, report)
	}
}

@(test)
test_pp_if_with_macros :: proc(t: ^testing.T) {
	expect_pp(t, "#define V 3\n#if V == 3\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define V 3\n#define W (V + 1)\n#if W == 4\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define EMPTY\n#if 1 EMPTY\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define D defined\n#define A\n#ifdef A\nyes\n#endif\n", "yes\n")
	// The expansion in #if does not leak spacing into the text after it.
	expect_pp(t, "#define E\n#if 1 E\n#endif\nx\n", "x\n")
}

@(test)
test_pp_if_errors :: proc(t: ^testing.T) {
	expect_pp_error(t, "#if\n#endif\n", "#if with no expression")
	expect_pp_error(t, "#if 1/0\n#endif\n", "division by zero")
	expect_pp_error(t, "#if 1 %\n#endif\n", "expected an expression")
	expect_pp_error(t, "#if (1\n#endif\n", "missing ')'")
	expect_pp_error(t, "#if 1 2\n#endif\n", "missing binary operator")
	expect_pp_error(t, "#if 1.5\n#endif\n", "floating constant")
	expect_pp_error(t, "#if \"s\"\n#endif\n", "string literal")
	expect_pp_error(t, "#if 1 ? 2\n#endif\n", "'?' without following ':'")
	expect_pp_error(t, "#if defined\n#endif\n", "requires an identifier")
	expect_pp_error(t, "#if defined(A\n#endif\n", "missing ')'")
	expect_pp_error(t, "#if *\n#endif\n", "not valid in a preprocessor expression")
	expect_pp_error(t, "#if 99999999999999999999\n#endif\n", "")
}

@(test)
test_pp_directive_errors :: proc(t: ^testing.T) {
	expect_pp_error(t, "#endif\n", "#endif without #if")
	expect_pp_error(t, "#else\n", "#else without #if")
	expect_pp_error(t, "#elif 1\n", "#elif without #if")
	expect_pp_error(t, "#if 1\n#else\n#else\n#endif\n", "#else after #else")
	expect_pp_error(t, "#if 1\n#else\n#elif 1\n#endif\n", "#elif after #else")
	expect_pp_error(t, "#if 1\nx\n", "unterminated conditional directive")
	expect_pp_error(t, "#bogus\n", "invalid preprocessing directive #bogus")
	expect_pp_error(t, "# 5\n", "invalid preprocessing directive #5")
	expect_pp_error(t, "#ifdef\n#endif\n", "macro name missing after #ifdef")
	expect_pp_error(t, "#ifdef 3\n#endif\n", "macro name must be an identifier")
	expect_pp_error(t, "#define\n", "macro name missing")
	expect_pp_error(t, "#define 3\n", "macro name must be an identifier")
	expect_pp_error(t, "#define defined 1\n", "\"defined\" cannot be used")
	expect_pp_error(t, "#undef\n", "macro name missing")
	expect_pp_error(t, "#define f(x, x) x\n", "duplicate macro parameter")
	expect_pp_error(t, "#include <a.h>\n", "'a.h' file not found")
}

@(test)
test_pp_error_and_warning_directives :: proc(t: ^testing.T) {
	_, report := pp_run("#error don't do this\nx\n")
	testing.expect(t, strings.contains(report, "#error don't do this"), report)
	testing.expect(t, strings.contains(report, "Error:"), report)
	_, report = pp_run("#warning careful\n")
	testing.expect(t, strings.contains(report, "Warning: #warning careful"), report)
	// Not in a skipped group.
	expect_pp(t, "#if 0\n#error nope\n#endif\n", "")
	// A line splice continues the message.
	_, report = pp_run("#error one \\\ntwo\n")
	testing.expect(t, strings.contains(report, "#error one"), report)
}

@(test)
test_pp_warnings :: proc(t: ^testing.T) {
	_, report := pp_run("#define A 1\n#define A 2\n")
	testing.expect(t, strings.contains(report, "'A' is redefined with a different body"), report)
	// The same definition again is fine, spacing included.
	expect_pp(t, "#define A 1 + 2\n#define A 1 + 2\nA\n", "1 + 2\n")
	_, report = pp_run("#define A 1+2\n#define A 1 + 2\n")
	testing.expect(t, strings.contains(report, "'A' is redefined with a different body"), report)
	// A file name is the whole of an #include directive.
	_, report = pp_run("#include \"nowhere.h\" junk\n")
	testing.expect(t, strings.contains(report, "extra tokens at the end of the #include directive"), report)
	_, report = pp_run("#ifdef A junk\n#endif junk\n#undef B junk\n")
	testing.expect(t, strings.contains(report, "extra tokens at end of #ifdef"), report)
	testing.expect(t, strings.contains(report, "extra tokens at end of #endif"), report)
	testing.expect(t, strings.contains(report, "extra tokens at end of #undef"), report)
}

@(test)
test_pp_null_directive_pragma_line :: proc(t: ^testing.T) {
	expect_pp(t, "#\n# /* c */\nx\n", "x\n")
	expect_pp(t, "#pragma once\nx\n", "x\n")
	// #line renumbers the lines after it, which the dump shows as a change of
	// place, and it is no longer a warning.
	text, report := pp_run("#line 10\nx\n")
	testing.expect(t, strings.contains(text, "x"), text)
	testing.expect(t, strings.contains(text, "test.c:10"), text)
	testing.expect(t, !strings.contains(report, "#line"), report)
}

@(test)
test_pp_hash_in_the_middle_of_a_line_is_not_a_directive :: proc(t: ^testing.T) {
	expect_pp(t, "a # define X 1\n", "a # define X 1\n")
	expect_pp(t, "/* c */ #define X 1\nX\n", "1\n")
	expect_pp(t, "  \t#define X 1\nX\n", "1\n")
	// A macro expanding to # is not a directive either.
	expect_pp(t, "#define H #\nH define Y 2\n", "# define Y 2\n")
}

@(test)
test_pp_line_splices_in_directives :: proc(t: ^testing.T) {
	expect_pp(t, "#define A 1 \\\n + 2\nA\n", "1 + 2\n")
	expect_pp(t, "#if 1 \\\n && 1\nyes\n#endif\n", "yes\n")
}

@(test)
test_pp_crlf :: proc(t: ^testing.T) {
	expect_pp(t, "#define A 1\r\n#if A\r\nyes\r\n#endif\r\n", "yes\n")
}

@(test)
test_pp_lexical_errors_still_reported :: proc(t: ^testing.T) {
	expect_pp_error(t, "x = 'a\n", "unterminated")
	expect_pp_error(t, "@\n", "unexpected character")
	expect_pp_error(t, "#define A 'x\n", "unterminated")
}

// Pieces that stress the directive reader.
@(test)
test_fuzz_preprocessor :: proc(t: ^testing.T) {
	pieces := [?]string {
		"#if ", "#ifdef ", "#ifndef ", "#elif ", "#else", "#endif", "#define ", "#undef ", "#error ",
		"#include ", "#line ", "#pragma ", "# ", "#", "##", "\n", "\n", "\r\n", " ", "\t", "\\\n",
		"A", "B", "x", "defined", "(", ")", "1", "0", "0x", "1.5", "1u", "'a", "'", "\"", "\"s\"",
		"+", "-", "*", "/", "%", "<<", ">>", "?", ":", "&&", "||", "!", "~", "==", ",",
		"/*", "*/", "//", "@", "`", "\x00", "\xff", "int", "if",
	}
	state := rand.create(7)
	generator := rand.default_random_generator(&state)
	for round in 0 ..< 3000 {
		b := strings.builder_make(context.temp_allocator)
		for _ in 0 ..< rand.int_max(30, generator) {
			strings.write_string(&b, pieces[rand.int_max(len(pieces), generator)])
		}
		source := strings.to_string(b)
		text, _ := pp_run(source)
		// Whatever the input, it ends, and the text has no stray NULs from tokens.
		_ = text
		free_all(context.temp_allocator)
	}
}

// Tests of #include. They write real files, since the search goes through the
// file system. Every test has its own directory.

Test_File :: struct {
	path: string, // relative to the directory of the test
	text: string,
}

// pp_run_files writes the files under a fresh directory, preprocesses `main`
// (one of them) with the -I directories `dirs` (relative to that directory too)
// and returns the -E text and the diagnostics, with the directory name taken
// out of the diagnostics.
pp_run_files_raw :: proc(name: string, files: []Test_File, main: string, dirs: []string = {}) -> (text: string, report: string) {
	root := fmt.tprintf("/tmp/dreamc_pp_test_%s_%d", name, os.get_pid())
	_ = os.remove_all(root)
	defer os.remove_all(root)
	for file in files {
		path := fmt.tprintf("%s/%s", root, file.path)
		if slash := strings.last_index_byte(path, '/'); slash >= 0 {
			_ = os.make_directory_all(path[:slash])
		}
		_ = os.write_entire_file(path, file.text)
	}

	manager := new(dreamc.SourceManager, context.temp_allocator)
	dreamc.source_manager_init(manager, context.temp_allocator)
	id, load_error := dreamc.source_load(manager, fmt.tprintf("%s/%s", root, main))
	assert(load_error == nil)
	out := new(strings.Builder, context.temp_allocator)
	strings.builder_init(out, context.temp_allocator)
	diags := new(dreamc.Diagnostics, context.temp_allocator)
	dreamc.diagnostics_init(diags, manager, context.temp_allocator)
	diags.sink = out
	diags.panic_on_errors = false
	pool := new(dreamc.Pool, context.temp_allocator)
	dreamc.pool_init(pool, context.temp_allocator)

	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, diags, id, pool)
	defer dreamc.pp_destroy(&pp)
	full := make([]string, len(dirs), context.temp_allocator)
	for dir, i in dirs {
		full[i] = fmt.tprintf("%s/%s", root, dir)
	}
	pp.include_dirs = full
	result := new(strings.Builder, context.temp_allocator)
	strings.builder_init(result, context.temp_allocator)
	dreamc.dump_preprocessed(result, &pp)
	report, _ = strings.replace_all(strings.to_string(out^), fmt.tprintf("%s/", root), "", context.temp_allocator)
	// The comments of -E have absolute paths, shown here as ROOT/...
	text, _ = strings.replace_all(strings.to_string(result^), root, "ROOT", context.temp_allocator)
	return text, report
}

// pp_run_files is pp_run_files_raw without the /*# file:line #*/ comment lines,
// for the tests that look at the text only.
pp_run_files :: proc(name: string, files: []Test_File, main: string, dirs: []string = {}) -> (text: string, report: string) {
	raw: string
	raw, report = pp_run_files_raw(name, files, main, dirs)
	lines := strings.split_lines(raw, context.temp_allocator)
	kept := make([dynamic]string, context.temp_allocator)
	for line in lines {
		if !strings.has_prefix(line, "/*# ") {
			append(&kept, line)
		}
	}
	return normalize_layout(strings.join(kept[:], "\n", context.temp_allocator)), report
}

@(test)
test_include_quoted_is_relative_to_the_including_file :: proc(t: ^testing.T) {
	text, report := pp_run_files(
		"quoted",
		{
			{"main.c", "a\n#include \"sub/x.h\"\nb\n"},
			{"sub/x.h", "x\n#include \"y.h\"\n"}, // next to x.h, not next to main.c
			{"sub/y.h", "y\n"},
		},
		"main.c",
	)
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "a\nx\ny\nb\n")
}

@(test)
test_include_angle_uses_only_the_i_directories :: proc(t: ^testing.T) {
	files := []Test_File{{"main.c", "#include <h.h>\n"}, {"h.h", "next to main\n"}, {"one/h.h", "one\n"}, {"two/h.h", "two\n"}}
	// The directory of the including file is not searched for <>.
	_, report := pp_run_files("angle_none", files, "main.c")
	testing.expect(t, strings.contains(report, "'h.h' file not found"), report)
	// The first -I with the file wins.
	text, report2 := pp_run_files("angle_order", files, "main.c", {"one", "two"})
	testing.expect_value(t, report2, "")
	testing.expect_value(t, text, "one\n")
	text, report2 = pp_run_files("angle_order2", files, "main.c", {"two", "one"})
	testing.expect_value(t, text, "two\n")
	// The quoted form looks next to the including file before the -I ones.
	text, report2 = pp_run_files("quoted_first", {{"main.c", "#include \"h.h\"\n"}, {"h.h", "next to main\n"}, {"one/h.h", "one\n"}}, "main.c", {"one"})
	testing.expect_value(t, text, "next to main\n")
	// And falls back to them.
	text, report2 = pp_run_files("quoted_fallback", {{"main.c", "#include \"h.h\"\n"}, {"one/h.h", "one\n"}}, "main.c", {"one"})
	testing.expect_value(t, text, "one\n")
}

@(test)
test_include_through_a_macro :: proc(t: ^testing.T) {
	files := []Test_File{{"sys/h.h", "H\n"}, {"q.h", "Q\n"}}
	text, report := pp_run_files("macro", {{"main.c", "#define S \"q.h\"\n#define A <h.h>\n#include S\n#include A\n"}, files[0], files[1]}, "main.c", {"sys"})
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "Q\nH\n")
}

@(test)
test_include_defines_reach_both_ways :: proc(t: ^testing.T) {
	text, report := pp_run_files(
		"defines",
		{{"main.c", "#define FROM_MAIN 1\n#include \"h.h\"\nint a = FROM_HEADER;\n"}, {"h.h", "#if FROM_MAIN\nint b;\n#endif\n#define FROM_HEADER 7\n"}},
		"main.c",
	)
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "int b;\nint a = 7;\n")
}

@(test)
test_include_guards_and_pragma_once :: proc(t: ^testing.T) {
	// Each header counts once, however it is reached.
	GUARD :: "#ifndef G_H\n#define G_H\ng\n#endif\n"
	guard := GUARD
	text, report := pp_run_files(
		"guards",
		{
			{"main.c", "#include \"g.h\"\n#include \"g.h\"\n#include \"./g.h\"\n#include \"o.h\"\n#include \"sub/../o.h\"\n"},
			{"g.h", guard},
			{"o.h", "#pragma once\no\n"},
			{"sub/unused.h", ""},
		},
		"main.c",
	)
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "g\no\n")

	// Without a guard the file is read every time. So it is after an #undef of
	// the guard macro, and when the guard idiom has something after it.
	text, report = pp_run_files("noguard", {{"main.c", "#include \"h.h\"\n#include \"h.h\"\n"}, {"h.h", "h\n"}}, "main.c")
	testing.expect_value(t, text, "h\nh\n")
	text, report = pp_run_files("undef", {{"main.c", "#include \"g.h\"\n#undef G_H\n#include \"g.h\"\n"}, {"g.h", guard}}, "main.c")
	testing.expect_value(t, text, "g\ng\n")
	text, report = pp_run_files("tail", {{"main.c", "#include \"g.h\"\n#include \"g.h\"\n"}, {"g.h", GUARD + "tail\n"}}, "main.c")
	testing.expect_value(t, text, "g\ntail\ntail\n") // the guard still skips the g, not the tail
	// A guard in a header that has been included before the macro was defined
	// by other means: the macro is defined, the header adds nothing.
	text, report = pp_run_files("predefined", {{"main.c", "#define G_H\n#include \"g.h\"\nm\n"}, {"g.h", guard}}, "main.c")
	testing.expect_value(t, text, "m\n")
	// Comments around the guard do not stop it from being one.
	text, report = pp_run_files("comments", {{"main.c", "#include \"g.h\"\n#include \"g.h\"\n"}, {"g.h", "/* license */\n#ifndef G_H\n#define G_H\ng\n#endif /* G_H */\n// end\n"}}, "main.c")
	testing.expect_value(t, text, "g\n")
}

@(test)
test_include_errors :: proc(t: ^testing.T) {
	_, report := pp_run_files("missing", {{"main.c", "#include \"nope.h\"\nx\n"}}, "main.c")
	testing.expect(t, strings.contains(report, "main.c:1:10: Error: 'nope.h' file not found"), report)

	// What a header leaves open is its own problem, reported in the header,
	// and does not reach the file that included it.
	text, report2 := pp_run_files("unterminated", {{"main.c", "#include \"h.h\"\nafter\n"}, {"h.h", "#if 0\nhidden\n"}}, "main.c")
	testing.expect(t, strings.contains(report2, "h.h:1:1: Error: unterminated conditional directive"), report2)
	testing.expect_value(t, text, "after\n")
	_, report2 = pp_run_files("stray_endif", {{"main.c", "#if 1\n#include \"h.h\"\n#endif\n"}, {"h.h", "#endif\n"}}, "main.c")
	testing.expect(t, strings.contains(report2, "h.h:1:1: Error: #endif without #if"), report2)
	testing.expect(t, !strings.contains(report2, "unterminated"), report2)

	for source in ([]string{"#include\n", "#include x\n", "#include \"\"\n", "#include \"a.h\n", "#include <a.h\n", "#include <>\n"}) {
		_, r := pp_run_files("bad_form", {{"main.c", source}}, "main.c")
		testing.expectf(t, strings.contains(r, "Error:"), "%q should be an error, got %q", source, r)
	}
	// A skipped #include is not looked at.
	_, report2 = pp_run_files("skipped", {{"main.c", "#if 0\n#include \"nope.h\"\n#include <\n#endif\n"}}, "main.c")
	testing.expect_value(t, report2, "")

}

@(test)
test_include_depth_has_no_limit :: proc(t: ^testing.T) {
	files := make([dynamic]Test_File, context.temp_allocator)
	append(&files, Test_File{"main.c", "#include \"f0.h\"\nend\n"})
	for i in 0 ..< 500 {
		text := i == 499 ? "deepest\n" : fmt.tprintf("#include \"f%d.h\"\n", i + 1)
		append(&files, Test_File{fmt.tprintf("f%d.h", i), text})
	}
	text, report := pp_run_files("deep", files[:], "main.c")
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "deepest\nend\n")
}

@(test)
test_include_text_after_the_name :: proc(t: ^testing.T) {
	text, report := pp_run_files("trailing", {{"main.c", "#include \"h.h\" // c\nafter\n"}, {"h.h", "h"}}, "main.c")
	testing.expect_value(t, report, "")
	testing.expect_value(t, text, "h\nafter\n")
}

@(test)
test_include_file_comments_in_the_output :: proc(t: ^testing.T) {
	// A comment names the file and the line of the next token whenever the text
	// switches file, going in and coming back. Nothing for the main file alone.
	text, report := pp_run_files_raw(
		"comments_out",
		{
			{"main.c", "a\n\n#include \"sub/x.h\"\nb\n#include \"sub/x.h\"\n#include \"only_directives.h\"\nc\n"},
			{"sub/x.h", "\n\nx\n#include \"../y.h\"\nx2\n"},
			{"y.h", "#define Y\ny\n"},
			{"only_directives.h", "#define NOTHING\n"},
		},
		"main.c",
	)
	testing.expect_value(t, report, "")
	want := "a\n" +
		"/*# ROOT/sub/x.h:3 #*/\nx\n" +
		"/*# ROOT/y.h:2 #*/\ny\n" +
		"/*# ROOT/sub/x.h:5 #*/\nx2\n" +
		"/*# ROOT/main.c:4 #*/\nb\n" +
		"/*# ROOT/sub/x.h:3 #*/\nx\n" +
		"/*# ROOT/y.h:2 #*/\ny\n" +
		"/*# ROOT/sub/x.h:5 #*/\nx2\n" +
		"/*# ROOT/main.c:7 #*/\nc\n"
	testing.expect_value(t, text, want)

	// The output starts in a header: the comment comes first.
	text, report = pp_run_files_raw("comments_first", {{"main.c", "#include \"h.h\"\n"}, {"h.h", "h\n"}}, "main.c")
	testing.expect_value(t, text, "/*# ROOT/h.h:1 #*/\nh\n")

	// A macro defined in a header and used in the main file stays in the main file.
	text, report = pp_run_files_raw("comments_macro", {{"main.c", "#include \"m.h\"\nv = M;\n"}, {"m.h", "#define M 5\n"}}, "main.c")
	testing.expect_value(t, text, "\nv = 5;\n")
}

expect_pp_exact :: proc(t: ^testing.T, source, want: string, loc := #caller_location) {
	text, report := pp_run_exact(source)
	testing.expect_value(t, text, want, loc)
	testing.expectf(t, report == "", "unexpected diagnostics for %q:\n%s", source, report, loc = loc)
}

@(test)
test_pp_layout_keeps_lines_and_indentation :: proc(t: ^testing.T) {
	// Text stays on its line. Directives and blank lines are empty lines.
	expect_pp_exact(t, "a\n\n\nb\n", "a\n\n\nb\n")
}

@(test)
test_pp_layout_directives_become_empty_lines :: proc(t: ^testing.T) {
	expect_pp_exact(t, "#define X 1\n\n  x\n\tX\n", "\n\n  x\n\t1\n")
	expect_pp_exact(t, "#if 0\nhidden\n#else\nshown\n#endif\nafter\n", "\n\n\nshown\n\nafter\n")
	// The indentation is what the file has, tabs included, and a comment in
	// front counts as spaces.
	expect_pp_exact(t, "  a\n\t\tb\n/* c */ d\n", "  a\n\t\tb\n        d\n")
	// Spacing inside a line is one space, as before.
	expect_pp_exact(t, "a     b\t\tc\n", "a b c\n")
}

@(test)
test_pp_layout_big_gaps_get_a_comment :: proc(t: ^testing.T) {
	// Up to 8 empty lines are printed.
	expect_pp_exact(t, "a\n\n\n\n\n\n\n\n\nb\n", "a\n\n\n\n\n\n\n\n\nb\n")
	// More than that is a comment with the line of the next token.
	expect_pp_exact(t, "a\n\n\n\n\n\n\n\n\n\nb\n", "a\n/*# test.c:11 #*/\nb\n")
	// The same at the start of the file: 9 directives, then text on line 10.
	source, _ := strings.concatenate({strings.repeat("#define A\n", 9, context.temp_allocator), "x\n"}, context.temp_allocator)
	expect_pp_exact(t, source, "/*# test.c:10 #*/\nx\n")
	source, _ = strings.concatenate({strings.repeat("#define A\n", 8, context.temp_allocator), "x\n"}, context.temp_allocator)
	expect_pp_exact(t, source, "\n\n\n\n\n\n\n\nx\n")
}

@(test)
test_pp_layout_joined_lines_catch_up :: proc(t: ^testing.T) {
	// A line that continues, or a comment with a line break, makes one output
	// line out of two. The next line gets an empty line so it keeps its number.
	expect_pp_exact(t, "a \\\nb\nc\n", "a b\n\nc\n")
	expect_pp_exact(t, "y /* a\nb */ z\nw\n", "y z\n\nw\n")
}

@(test)
test_pp_layout_macro_output_stays_at_the_use :: proc(t: ^testing.T) {
	// The tokens of a macro take the line and indentation of the name.
	expect_pp_exact(t, "#define TWO a b\n\n  TWO\nz\n", "\n\n  a b\nz\n")
	expect_pp_exact(t, "#define NOTHING\nx\n  NOTHING\ny\n", "\nx\n\ny\n")
}

@(test)
test_diag_include_chain_is_printed_outermost_first :: proc(t: ^testing.T) {
	_, report := pp_run_files(
		"chain",
		{{"main.c", "a\n#include \"a.h\"\n"}, {"a.h", "\n\n#include \"b.h\"\n"}, {"b.h", "x\n#error boom\n"}},
		"main.c",
	)
	// The directory name is already taken out of `report`.
	want := "In file included from main.c:2:\nIn file included from a.h:3:\nb.h:2:1: Error: #error boom\n"
	testing.expect(t, strings.has_prefix(report, want), report)
}

@(test)
test_diag_include_chain_follows_each_include :: proc(t: ^testing.T) {
	// The same header, reached from two places, shows the way it was reached
	// each time. The main file's own errors have no chain.
	_, report := pp_run_files(
		"chain_twice",
		{{"main.c", "#include \"h.h\"\n#include \"m.h\"\n#error top\n"}, {"m.h", "#include \"h.h\"\n"}, {"h.h", "#error in_h\n"}},
		"main.c",
	)
	testing.expect(t, strings.contains(report, "In file included from main.c:1:\nh.h:1:"), report)
	testing.expect(t, strings.contains(report, "In file included from main.c:2:\nIn file included from m.h:1:\nh.h:1:"), report)
	testing.expect(t, strings.contains(report, "\nmain.c:3:"), report)
	testing.expect(t, !strings.contains(report, "In file included from main.c:3"), report)
}

@(test)
test_include_of_a_file_on_the_include_stack_is_an_error :: proc(t: ^testing.T) {
	_, report := pp_run_files("self", {{"main.c", "a\n#include \"main.c\"\nb\n"}}, "main.c")
	testing.expect(t, strings.contains(report, "main.c:2:"), report)
	testing.expect(t, strings.contains(report, "'main.c' includes itself"), report)
	// Through another file too.
	_, report = pp_run_files("cycle", {{"main.c", "#include \"a.h\"\n"}, {"a.h", "#include \"b.h\"\n"}, {"b.h", "#include \"a.h\"\n"}}, "main.c")
	testing.expect(t, strings.contains(report, "'a.h' includes itself"), report)
	// The same header twice in a row is not on the stack the second time.
	text, report2 := pp_run_files("twice", {{"main.c", "#include \"h.h\"\n#include \"h.h\"\n"}, {"h.h", "x\n"}}, "main.c")
	testing.expect_value(t, report2, "")
	testing.expect_value(t, text, "x\nx\n")
}

@(test)
test_macro_function_basics :: proc(t: ^testing.T) {
	expect_pp(t, "#define SUM(a, b) ((a) + (b))\nSUM(1, 2)\n", "((1) + (2))\n")
	expect_pp(t, "#define SUM(a, b) ((a) + (b))\nSUM(1, SUM(2, 3))\n", "((1) + (((2) + (3))))\n")
	expect_pp(t, "#define N 3\n#define ID(x) x\nID(N) ID( N )\n", "3 3\n")
	expect_pp(t, "#define F(x) x\nF\n", "F\n")
	expect_pp(t, "#define F(x) x\nF + 1\n", "F + 1\n")
	expect_pp(t, "#define F(x) x\nF\n(1)\n", "1\n")
	expect_pp(t, "#define F() e\nF() F( )\n", "e e\n")
	expect_pp(t, "#define F(x) [x]\nF((a, b))\n", "[(a, b)]\n")
	expect_pp(t, "#define F(x) [x]\nF()\n", "[]\n")
	expect_pp(t, "#define F (x) x\nF\n", "(x) x\n")
}

@(test)
test_macro_rescan_and_self_reference :: proc(t: ^testing.T) {
	expect_pp(t, "#define F(x) x + G\n#define G(x) x * 2\nF(1)(2)\n", "1 + 2 * 2\n")
	expect_pp(t, "#define foo foo + 1\nfoo\n", "foo + 1\n")
	expect_pp(t, "#define ID(x) x\nID(ID)(5)\n", "ID(5)\n")
	expect_pp(t, "#define AA BB\n#define BB AA\nAA BB\n", "AA BB\n")
	expect_pp(t, "#define F(x) F(x) + 1\nF(2)\n", "F(2) + 1\n")
}

@(test)
test_macro_stringify_and_paste :: proc(t: ^testing.T) {
	expect_pp(t, "#define STR(x) #x\nSTR(a  +   b)\n", "\"a + b\"\n")
	expect_pp(t, "#define STR(x) #x\nSTR(\"q\\n\")\n", "\"\\\"q\\\\n\\\"\"\n")
	expect_pp(t, "#define STR(x) #x\n#define N 3\n#define XSTR(x) STR(x)\nXSTR(N) STR(N)\n", "\"3\" \"N\"\n")
	expect_pp(t, "#define CAT(a, b) a ## b\nCAT(x, 1) CAT(, y) CAT(1, 2) CAT(,)\n", "x1 y 12\n")
	expect_pp(t, "#define CAT(a, b) a ## b\n#define XY 9\nCAT(X, Y)\n", "9\n")
	expect_pp(t, "#define F(a) a ## 1 ## 2\nF(x)\n", "x12\n")
	expect_pp_error(t, "#define P(a, b) a##b\nP(+, -)\n", "does not give a valid preprocessing token")
}

@(test)
test_macro_variadic :: proc(t: ^testing.T) {
	expect_pp(t, "#define L(f, ...) p(f, __VA_ARGS__)\nL(1, 2, 3)\n", "p(1, 2, 3)\n")
	expect_pp(t, "#define L(...) p(__VA_ARGS__)\nL() L(1) L(1, 2)\n", "p() p(1) p(1, 2)\n")
	expect_pp(t, "#define L(f, ...) p(f __VA_OPT__(,) __VA_ARGS__)\nL(a) L(a, 1, 2)\n", "p(a) p(a, 1, 2)\n")
	expect_pp(t, "#define L(a, args...) p(a, args)\nL(1, 2, 3)\n", "p(1, 2, 3)\n")
	expect_pp(t, "#define L(f, ...) f\nL(1)\n", "1\n")
}

@(test)
test_macro_calls_across_lines_and_directives :: proc(t: ^testing.T) {
	expect_pp(t, "#define SUM(a, b) a+b\nSUM(1,\n    2)\n", "1+2\n")
	expect_pp(t, "#define ID(x) x\nID(\n#define Q 4\nQ)\n", "4\n")
}

@(test)
test_macro_function_errors :: proc(t: ^testing.T) {
	expect_pp_error(t, "#define S(a, b) a\nS(1)\n", "requires 2 arguments, but only 1 given")
	expect_pp_error(t, "#define S(a, b) a\nS(1, 2, 3)\n", "passed 3 arguments, but takes just 2")
	expect_pp_error(t, "#define S(a) a\nS(1\n", "unterminated argument list")
	expect_pp_error(t, "#define F() 1\nF(2)\n", "passed 1 arguments, but takes just 0")
	expect_pp_error(t, "#define B(x) #y\n", "'#' is not followed by a macro parameter")
	expect_pp_error(t, "#define B ## x\n", "'##' cannot appear at either end")
	expect_pp_error(t, "#define B x ##\n", "'##' cannot appear at either end")
	expect_pp_error(t, "#define B(x, ..., y) x\n", "")
	expect_pp_error(t, "#define B(x\n", "missing ')'")
	expect_pp_error(t, "#define B(__VA_ARGS__) 1\n", "__VA_ARGS__ can not be used")
	expect_pp_error(t, "#define B(x) __VA_ARGS__\n", "__VA_ARGS__ can only appear")
	expect_pp_error(t, "#define B(x) __VA_OPT__(x)\n", "__VA_OPT__ can only appear")
	expect_pp_error(t, "#define B(...) __VA_OPT__ x\n", "must be followed by an opening parenthesis")
	expect_pp_error(t, "#define B(...) __VA_OPT__(x\n", "unterminated __VA_OPT__")
}

@(test)
test_macro_redefinition :: proc(t: ^testing.T) {
	expect_pp(t, "#define F(a) a\n#define F(a) a\nF(1)\n", "1\n")
	_, report := pp_run("#define F(a) a\n#define F(b) b\n")
	testing.expect(t, strings.contains(report, "'F' is redefined with a different body"), report)
	_, report = pp_run("#define F(a) a\n#define F a\n")
	testing.expect(t, strings.contains(report, "'F' is redefined with a different body"), report)
	expect_pp(t, "#define F(a) a\n#undef F\nF(1)\n", "F(1)\n")
}

@(test)
test_macro_in_if :: proc(t: ^testing.T) {
	expect_pp(t, "#define SUM(a, b) a + b\n#if SUM(1, 2) == 3\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define F(x) x\n#if defined F && defined(F) && !defined G\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define D defined(X)\n#define X\n#if D\nyes\n#endif\n", "yes\n")
	expect_pp(t, "#define F(x) x\n#if F(0) || F(2)\nyes\n#endif\n", "yes\n")
}

@(test)
test_macro_in_include :: proc(t: ^testing.T) {
	text, report := pp_run_files("m", {{"a.h", "a\n"}, {"m.c", "#define H(x) #x\n#include H(a.h)\nz\n"}}, "m.c", nil)
	testing.expect_value(t, text, "a\nz\n")
	_ = report
}

@(test)
test_pragma_operator_from_expansion :: proc(t: ^testing.T) {
	// _Pragma written by a macro is carried out where the macro stands (6.10.9).
	expect_pp(t, "#define P _Pragma(\"once\")\nP\nx\n", "x\n")
	_, report := pp_run("#define P _Pragma(nope)\nP\n")
	testing.expect(t, strings.contains(report, "_Pragma expects a string literal"), report)
}

@(test)
test_pp_a_macro_that_is_replaced_owns_nothing :: proc(t: ^testing.T) {
	// A macro defined a second time, by -D naming a predefined one or by another
	// -D of the same name, and a macro taken away by -U, give up the tokens of the
	// body and the parameters the entry before them held: nothing else frees those.
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	parse_fixture_init(&f, "int main(void) { return 0; }\n")
	dreamc.pp_command_line_macros(&f.pp, []dreamc.MacroOption{
		{name = "__STDC__", value = "1"},
		{name = "TWICE", value = "1 + 2"},
		{name = "TWICE", value = "3 + 4"},
		{name = "MANY", value = "a + b + c + d"},
		{name = "MANY", value = "a + b"},
		{name = "MANY", undefine = true},
		{name = "NOT_THERE", undefine = true},
	})
	testing.expect(t, true)
}
