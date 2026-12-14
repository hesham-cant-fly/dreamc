package unit

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// A source file and the pieces that parse it, for the parser tests.
ParseFixture :: struct {
	manager: dreamc.SourceManager,
	diags:   dreamc.Diagnostics,
	pool:    dreamc.Pool,
	ast:     dreamc.Ast,
	pp:      dreamc.Preprocessor,
	parser:  dreamc.Parser,
	report:  strings.Builder,
}

// parse_fixture_init prepares `source` for parsing and parses nothing yet.
parse_fixture_init :: proc(f: ^ParseFixture, source: string) {
	f.report = strings.builder_make()
	dreamc.source_manager_init(&f.manager)
	id := dreamc.source_add(&f.manager, "test.c", source)
	dreamc.diagnostics_init(&f.diags, &f.manager)
	f.diags.sink = &f.report
	f.diags.panic_on_errors = false
	dreamc.pool_init(&f.pool)
	dreamc.ast_init(&f.ast)
	dreamc.pp_init(&f.pp, &f.diags, id, &f.pool)
	dreamc.parser_init(&f.parser, &f.pp, &f.ast)
}

parse_fixture_destroy :: proc(f: ^ParseFixture) {
	dreamc.parser_destroy(&f.parser)
	dreamc.pp_destroy(&f.pp)
	dreamc.ast_destroy(&f.ast)
	dreamc.pool_destroy(&f.pool)
	dreamc.diagnostics_destroy(&f.diags)
	dreamc.source_manager_destroy(&f.manager)
	strings.builder_destroy(&f.report)
}

// parse_and_dump parses source and returns what --ast prints, plus whether the
// parse went through.
parse_and_dump :: proc(f: ^ParseFixture, source: string) -> (text: string, ok: bool) {
	parse_fixture_init(f, source)
	ok = dreamc.parser_parse(&f.parser)
	if ok {
		dump := strings.builder_make()
		defer strings.builder_destroy(&dump)
		dreamc.dump_ast(&dump, &f.ast, &f.pool, &f.manager)
		text = strings.clone(strings.to_string(dump))
	}
	return text, ok
}

@(test)
parse_a_function :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int main(void) { return 0; }")
	defer delete(text)
	testing.expect(t, ok)
	want := `translation_unit
  function_def int main(void)
    compound_stmt
      return_stmt
        int_literal 0
`
	testing.expect_value(t, text, want)
}

@(test)
parse_binary_precedence :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f(void) { return 1 + 2 * 3; }")
	defer delete(text)
	testing.expect(t, ok)
	// '*' binds tighter than '+', so it is the child of the '+'.
	want := `translation_unit
  function_def int f(void)
    compound_stmt
      return_stmt
        binary_expr +
          int_literal 1
          binary_expr *
            int_literal 2
            int_literal 3
`
	testing.expect_value(t, text, want)
}

@(test)
parse_typedef_name_is_a_type :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "typedef int T;\nT x;\n")
	defer delete(text)
	testing.expect(t, ok)
	want := `translation_unit
  declaration typedef int T
  declaration T x
`
	testing.expect_value(t, text, want)
}

@(test)
parse_declarator_shapes :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	source := "int (*f)(int);\nchar **argv[];\nvoid (*signal(int, void (*)(int)))(int);\n"
	text, ok := parse_and_dump(&f, source)
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, "declaration int (*f)(int)"))
	testing.expect(t, strings.contains(text, "declaration char **argv[]"))
	testing.expect(t, strings.contains(text, "declaration void (*signal(int, void (*)(int)))(int)"))
}

@(test)
parse_struct_bit_field_and_enum :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "struct S { unsigned a : 3; int b; };\nenum E { A, B = 2 };\n")
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, "field_decl unsigned a : 3"))
	testing.expect(t, strings.contains(text, "field_decl int b"))
	testing.expect(t, strings.contains(text, "enumerator A"))
	testing.expect(t, strings.contains(text, "enumerator B"))
}

@(test)
parse_statements :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	source := `int f(int n) {
	if (n > 0) { n--; } else { n++; }
	while (n) { n = n - 1; }
	do { n++; } while (n < 3);
	for (int i = 0; i < n; i++) { continue; }
	switch (n) { case 1: break; default: goto done; }
	done: return n;
}
`
	text, ok := parse_and_dump(&f, source)
	defer delete(text)
	testing.expect(t, ok)
	for name in ([]string{"if_stmt", "while_stmt", "do_while_stmt", "for_stmt", "switch_stmt", "case_stmt", "default_stmt", "goto_stmt", "labeled_stmt", "continue_stmt", "break_stmt"}) {
		testing.expectf(t, strings.contains(text, name), "%s missing from the tree", name)
	}
}

@(test)
parse_initializers :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	source := "struct P { int x, y; };\nstruct P p = {.y = 2, .x = 1};\nint a[3] = {[1] = 5};\n"
	text, ok := parse_and_dump(&f, source)
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, "field_designator .y"))
	testing.expect(t, strings.contains(text, "index_designator"))
}

@(test)
parse_reports_one_error_and_stops :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	_, ok := parse_and_dump(&f, "int f( { return 0; }\n")
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(strings.to_string(f.report), "expected"))
}

@(test)
parse_needs_the_semicolon :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f(void) { return 0 }\n")
	defer delete(text)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(strings.to_string(f.report), "expected Semicolon"))
}
