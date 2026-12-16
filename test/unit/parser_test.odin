package unit

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// A source file and the pieces that parse and check it, for the tests of the
// front end.
ParseFixture :: struct {
	// Whether the fixture holds something to put away. A fixture may be given a
	// second source, and what the first one built is freed before it is.
	initialized: bool,
	manager:     dreamc.SourceManager,
	diags:   dreamc.Diagnostics,
	pool:    dreamc.Pool,
	ast:     dreamc.Ast,
	pp:      dreamc.Preprocessor,
	parser:  dreamc.Parser,
	report:  strings.Builder,
}

// parse_fixture_init prepares `source` for parsing and parses nothing yet. A test
// that works through a list of sources gives the fixture each one in turn, so what
// the last source built is put away here rather than left to the end.
parse_fixture_init :: proc(f: ^ParseFixture, source: string) {
	if f.initialized {
		parse_fixture_destroy(f)
	}
	f.initialized = true
	f.report = strings.builder_make()
	dreamc.source_manager_init(&f.manager)
	id := dreamc.source_add(&f.manager, "test.c", source)
	dreamc.diagnostics_init(&f.diags, &f.manager)
	f.diags.sink = &f.report
	f.diags.panic_on_errors = false
	dreamc.pool_init(&f.pool)
	dreamc.ast_init(&f.ast)
	dreamc.pp_init(&f.pp, &f.diags, id, &f.pool)
	dreamc.parser_init(&f.parser, &f.pp, &f.ast, .C11)
}

parse_fixture_destroy :: proc(f: ^ParseFixture) {
	if !f.initialized {
		return
	}
	f.initialized = false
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
	// The tree is dumped even when the parse reported errors: what could be read
	// is in it, which is what the recovery tests look at.
	text = dump_json(f)
	return text, ok
}

// dump_json is what --ast prints for the tree of the fixture.
dump_json :: proc(f: ^ParseFixture) -> string {
	dump := strings.builder_make()
	defer strings.builder_destroy(&dump)
	dreamc.dump_ast_json(&dump, &f.ast, &f.pool, &f.manager)
	return strings.clone(strings.to_string(dump))
}

// check_and_dump parses, type checks, and returns the tree as --ast --check
// prints it.
check_and_dump :: proc(f: ^ParseFixture, source: string) -> (text: string, ok: bool) {
	parse_fixture_init(f, source)
	if !dreamc.parser_parse(&f.parser) {
		return "", false
	}
	sema: dreamc.Sema
	ok = dreamc.sema_check(&sema, &f.ast, &f.pool, &f.diags)
	if ok {
		text = dump_json(f)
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
	testing.expect(t, strings.contains(text, `"kind": "translation_unit"`))
	testing.expect(t, strings.contains(text, `"kind": "function_def"`))
	testing.expect(t, strings.contains(text, `"text": "int main(void)"`))
	testing.expect(t, strings.contains(text, `"kind": "return_stmt"`))
}

@(test)
parse_json_is_stable :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int x;\n")
	defer delete(text)
	testing.expect(t, ok)
	want := `{
  "kind": "translation_unit",
  "decls": [
    {
      "kind": "declaration",
      "text": "int x",
      "specs": {
        "kind": "decl_specs",
        "text": "int",
        "qualifiers": [],
        "builtins": [
          "int"
        ]
      },
      "declarators": [
        {
          "kind": "init_declarator",
          "declarator": {
            "kind": "declarator",
            "text": "x",
            "pointers": [],
            "direct": {
              "kind": "ident_declarator",
              "name": "x"
            }
          }
        }
      ]
    }
  ]
}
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
	// '*' binds tighter than '+', so it is the right side of the '+'.
	plus := strings.index(text, `"op": "+"`)
	times := strings.index(text, `"op": "*"`)
	testing.expect(t, plus >= 0 && times > plus)
}

@(test)
parse_typedef_name_is_a_type :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "typedef int T;\nT x;\n")
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, `"kind": "typedef_name"`))
	testing.expect(t, strings.contains(text, `"name": "T"`))
}

@(test)
parse_declarator_shapes :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	source := "int (*f)(int);\nchar **argv[];\nvoid (*signal(int, void (*)(int)))(int);\n"
	text, ok := parse_and_dump(&f, source)
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, `"text": "int (*f)(int)"`))
	testing.expect(t, strings.contains(text, `"text": "char **argv[]"`))
	testing.expect(t, strings.contains(text, `"text": "void (*signal(int, void (*)(int)))(int)"`))
}

@(test)
parse_struct_bit_field_and_enum :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "struct S { unsigned a : 3; int b; };\nenum E { A, B = 2 };\n")
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, `"kind": "struct_type"`))
	testing.expect(t, strings.contains(text, `"text": "unsigned a : 3"`))
	testing.expect(t, strings.contains(text, `"kind": "enum_type"`))
	testing.expect(t, strings.contains(text, `"name": "B"`))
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
	testing.expect(t, strings.contains(text, `"kind": "field_designator"`))
	testing.expect(t, strings.contains(text, `"kind": "index_designator"`))
}

@(test)
parse_reports_an_error_and_keeps_the_rest :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f( { return 0; }\n")
	defer delete(text)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(strings.to_string(f.report), "expected"))
}

@(test)
parse_reports_several_errors :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	source := "int f(void) {\n\tint x = ;\n\tint y = 2;\n\treturn y +;\n}\n\nint g(void) { return 0; }\n"
	text, ok := parse_and_dump(&f, source)
	defer delete(text)
	testing.expect(t, !ok)
	report := strings.to_string(f.report)
	testing.expect(t, strings.contains(report, "expected an expression, found Semicolon"))
	// Both errors are reported, and what comes after them is still parsed.
	testing.expect(t, strings.contains(text, `"name": "y"`))
	testing.expect(t, strings.contains(text, `"text": "int g(void)"`))
}

@(test)
parse_recovers_at_a_block_boundary :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f(void) { return 0 }\nint g(void) { return 1; }\n")
	defer delete(text)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(strings.to_string(f.report), "expected ';'"))
	testing.expect(t, strings.contains(text, `"text": "int g(void)"`))
}

@(test)
parse_needs_the_semicolon :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f(void) { return 0 }\n")
	defer delete(text)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(strings.to_string(f.report), "expected ';'"))
}

@(test)
ast_after_checking_carries_types :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := check_and_dump(&f, "int f(void) { char c = 0; return c; }\n")
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(text, `"type": "char"`))
}

@(test)
ast_without_checking_has_no_types :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	text, ok := parse_and_dump(&f, "int f(void) { return 0; }\n")
	defer delete(text)
	testing.expect(t, ok)
	testing.expect(t, !strings.contains(text, `"type":`))
}
