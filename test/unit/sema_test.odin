package unit

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// check_source parses and checks source, and returns the diagnostics it printed.
check_source :: proc(f: ^ParseFixture, source: string) -> (report: string, ok: bool) {
	parse_fixture_init(f, source)
	if !dreamc.parser_parse(&f.parser) {
		return strings.clone(strings.to_string(f.report)), false
	}
	sema: dreamc.Sema
	ok = dreamc.sema_check(&sema, &f.ast, &f.pool, &f.diags)
	return strings.clone(strings.to_string(f.report)), ok
}

// return_type_of checks source and returns the C spelling of the type of the
// expression of the first return statement of its first function, which is the
// expression the tests below care about. The caller owns the result.
return_type_of :: proc(source: string) -> string {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	parse_fixture_init(&f, source)
	if !dreamc.parser_parse(&f.parser) {
		return strings.clone("<parse error>")
	}
	sema: dreamc.Sema
	dreamc.sema_check(&sema, &f.ast, &f.pool, &f.diags)
	unit := f.ast.nodes[f.ast.root].data.(dreamc.TranslationUnit)
	decls := dreamc.ast_list(&f.ast, unit.decls)
	function := f.ast.nodes[decls[0]].data.(dreamc.FunctionDef)
	body := f.ast.nodes[function.body].data.(dreamc.CompoundStmt)
	for item in dreamc.ast_list(&f.ast, body.items) {
		statement, is_return := f.ast.nodes[item].data.(dreamc.ReturnStmt)
		if is_return && statement.value != dreamc.NULL_NODE {
			return strings.clone(dreamc.type_text(&f.pool, f.ast.nodes[statement.value].type))
		}
	}
	return strings.clone("<no return>")
}

@(test)
sema_accepts_valid_code :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, `typedef struct Point { int x, y; } Point;
int add(int a, int b);
int main(void) {
	Point p = {.x = 1, .y = 2};
	int total = 0;
	for (int i = 0; i < 3; i++) {
		total += add(p.x, p.y);
	}
	return total;
}
`)
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_undeclared_name :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { return missing; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "'missing' is not declared"))
}

@(test)
sema_reports_case_values_that_meet_after_conversion :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// Both labels are 0 once they are converted to the type of the switch (6.8.4.2p3).
	report, ok := check_source(&f, "int main(void) { switch (0) { case 0: return 0; case 4294967296LL: return 1; } return 2; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "already has the value 0"), report)
	// A label of its own is fine, even when it is out of the type's range.
	report2, ok2 := check_source(&f, "int main(void) { switch (0) { case 2147483648: return 0; } return 1; }\n")
	defer delete(report2)
	testing.expect(t, ok2, report2)
}

@(test)
sema_reports_wrong_argument_count :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int add(int a, int b);\nint main(void) { return add(1); }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "this function takes 2 arguments, but 1 were given"))
}

@(test)
sema_reports_unknown_member :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "struct P { int x; };\nint main(void) { struct P p; return p.y; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "struct P has no member named 'y'"))
}

@(test)
sema_alignas_lays_out_a_member :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// The member that asks for sixteen bytes moves the member after it past its
	// own four, and the record is aligned to sixteen with it (6.7.5).
	report, ok := check_source(&f, `struct line { char tag; _Alignas(16) int value; char tail; };
_Static_assert(sizeof(struct line) == 32, "the record is thirty two bytes");
_Static_assert(_Alignof(struct line) == 16, "the record is aligned to sixteen");
int main(void) { return 0; }
`)
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_alignas_weaker_than_the_type :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "_Alignas(2) int x;\nint main(void) { return x; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the alignment is weaker than the one the type needs"))
}

@(test)
sema_reports_alignas_that_is_not_a_power_of_two :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "_Alignas(3) int x;\nint main(void) { return x; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "an alignment must be a positive power of two"))
}

@(test)
sema_reports_alignas_on_a_typedef :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "typedef _Alignas(16) int T;\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a typedef cannot ask for an alignment"))
}

@(test)
sema_reports_alignas_on_a_function :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "_Alignas(16) int f(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a function cannot ask for an alignment"))
}

@(test)
sema_reports_alignas_on_a_parameter :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "void f(_Alignas(16) int p) { (void)p; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a parameter cannot ask for an alignment"))
}

@(test)
sema_reports_alignas_on_a_register_object :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { register _Alignas(16) int r; r = 1; return r; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "an object declared register cannot ask for an alignment"))
}

@(test)
sema_reports_alignas_on_a_bit_field :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "struct S { _Alignas(8) int b : 3; };\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a bit-field cannot ask for an alignment"))
}

@(test)
sema_accepts_alignas_above_the_stack_alignment :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// The frame places such an object while the function runs, so a request past
	// the sixteen bytes the stack gives is a request like any other (6.7.5).
	report, ok := check_source(&f, "int main(void) { _Alignas(64) int local; local = 1; return local; }\n")
	defer delete(report)
	testing.expectf(t, ok, "%s", report)
}

@(test)
sema_reports_bad_assignment :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { int x; x = \"text\"; return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "cannot use a value of type char * for the assignment of type int"))
}

@(test)
sema_allows_the_null_pointer_constant :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { int *p = 0; p = 0; return p == 0; }\n")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_break_outside_loop :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { break; return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "'break' outside of a loop or a switch"))
}

@(test)
sema_reports_missing_return_value :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int f(void) { return; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the function must return a value of type int"))
}

@(test)
sema_reports_undefined_label :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { goto nowhere; return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the label 'nowhere' is not defined"))
}

@(test)
sema_reports_static_assert_failure :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "_Static_assert(sizeof(int) == 8, \"int is 8 bytes\");\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "static assertion failed: int is 8 bytes"))
}

@(test)
sema_promotes_char_to_int :: proc(t: ^testing.T) {
	got := return_type_of("int f(char a, char b) { return a + b; }\n")
	defer delete(got)
	testing.expect_value(t, got, "int")
}

@(test)
sema_converts_to_unsigned :: proc(t: ^testing.T) {
	got := return_type_of("int f(unsigned a, int b) { return a + b; }\n")
	defer delete(got)
	testing.expect_value(t, got, "unsigned int")
}

@(test)
sema_widens_to_the_longer_type :: proc(t: ^testing.T) {
	integer := return_type_of("int f(long a, int b) { return a + b; }\n")
	defer delete(integer)
	testing.expect_value(t, integer, "long")
	floating := return_type_of("int f(float a, double b) { return a + b; }\n")
	defer delete(floating)
	testing.expect_value(t, floating, "double")
}

@(test)
sema_pointer_arithmetic_keeps_the_pointer :: proc(t: ^testing.T) {
	got := return_type_of("int f(int *p) { return p + 1; }\n")
	defer delete(got)
	testing.expect_value(t, got, "int *")
}

@(test)
sema_arrays_decay_to_pointers :: proc(t: ^testing.T) {
	got := return_type_of("int f(void) { int a[4]; return a[0]; }\n")
	defer delete(got)
	testing.expect_value(t, got, "int")
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------

layout_fixture :: proc(t: ^testing.T) -> (dreamc.Pool, bool) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	return pool, true
}

@(test)
layout_pads_the_members_of_a_struct :: proc(t: ^testing.T) {
	pool, _ := layout_fixture(t)
	defer dreamc.pool_destroy(&pool)
	types := &pool.types
	record := dreamc.types_add_record(types, .Struct, dreamc.NULL_STRING)
	fields := []dreamc.RecordField{
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_CHAR, bit_width = -1},
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_INT, bit_width = -1},
	}
	dreamc.types_complete_record(types, record, fields)
	testing.expect_value(t, dreamc.type_size(types, record), u64(8))
	testing.expect_value(t, dreamc.type_align(types, record), u64(4))
}

@(test)
layout_of_a_union_is_its_largest_member :: proc(t: ^testing.T) {
	pool, _ := layout_fixture(t)
	defer dreamc.pool_destroy(&pool)
	types := &pool.types
	array := dreamc.types_add_array(types, dreamc.TYPE_CHAR, 8)
	record := dreamc.types_add_record(types, .Union, dreamc.NULL_STRING)
	fields := []dreamc.RecordField{
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_INT, bit_width = -1},
		{name = dreamc.NULL_STRING, type = array, bit_width = -1},
	}
	dreamc.types_complete_record(types, record, fields)
	testing.expect_value(t, dreamc.type_size(types, record), u64(8))
	testing.expect_value(t, dreamc.type_align(types, record), u64(4))
}

@(test)
layout_packs_bit_fields :: proc(t: ^testing.T) {
	pool, _ := layout_fixture(t)
	defer dreamc.pool_destroy(&pool)
	types := &pool.types
	record := dreamc.types_add_record(types, .Struct, dreamc.NULL_STRING)
	fields := []dreamc.RecordField{
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_UINT, bit_width = 4},
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_UINT, bit_width = 4},
	}
	dreamc.types_complete_record(types, record, fields)
	// An object of unnamed bit-fields is as long as the bits it uses and no longer:
	// the fields share one byte and neither raises the alignment, which is what gcc
	// gives the same declaration (6.7.2.1).
	testing.expect_value(t, dreamc.type_size(types, record), u64(1))
	testing.expect_value(t, dreamc.type_align(types, record), u64(1))
	// A member after a run of bit-fields starts at the byte that follows the bits
	// used, so a char after four bits lands at offset one.
	after := dreamc.types_add_record(types, .Struct, dreamc.NULL_STRING)
	after_fields := []dreamc.RecordField{
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_UINT, bit_width = 4},
		{name = dreamc.NULL_STRING, type = dreamc.TYPE_CHAR, bit_width = -1},
	}
	dreamc.types_complete_record(types, after, after_fields)
	testing.expect_value(t, dreamc.type_size(types, after), u64(2))
	after_record := dreamc.types_get(types, after).data.(dreamc.RecordType)
	testing.expect_value(t, dreamc.field_offset(types, after_record, 1), u64(1))
}

@(test)
layout_of_the_builtin_types :: proc(t: ^testing.T) {
	pool, _ := layout_fixture(t)
	defer dreamc.pool_destroy(&pool)
	types := &pool.types
	testing.expect_value(t, dreamc.type_size(types, dreamc.TYPE_CHAR), u64(1))
	testing.expect_value(t, dreamc.type_size(types, dreamc.TYPE_SHORT), u64(2))
	testing.expect_value(t, dreamc.type_size(types, dreamc.TYPE_INT), u64(4))
	testing.expect_value(t, dreamc.type_size(types, dreamc.TYPE_LONG), u64(8))
	testing.expect_value(t, dreamc.type_size(types, dreamc.TYPE_LDOUBLE), u64(16))
	pointer := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.type_size(types, pointer), u64(8))
}

@(test)
sema_allows_a_tentative_definition :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int x;\nint x;\nint main(void) { return x; }\n")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_two_types_for_one_name :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int x;\ndouble x;\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "is declared with two different types"))
}

@(test)
sema_reports_two_definitions :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int x = 1;\nint x = 2;\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "is defined twice"))
}

@(test)
sema_reports_a_repeated_case_value :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { switch (1) { case 1: break; case 1: break; } return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "another case of this switch already has the value"))
}

@(test)
sema_reports_a_second_default :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { switch (1) { default: break; default: break; } return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a switch may have only one 'default'"))
}

@(test)
sema_allows_one_value_in_two_switches :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int main(void) { switch (1) { case 1: break; } switch (2) { case 1: break; } return 0; }\n")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_accepts_a_member_of_a_pointer_as_an_object :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// p->m is (*p).m, and *p is an object whatever p holds, which is what
	// offsetof is built on (6.5.3.2).
	report, ok := check_source(&f, `struct pair { int a, b; };
int main(void) {
	struct pair p;
	struct pair *q = &p;
	int *x = &q->b;
	int *y = &((struct pair *)0)->b;
	return x == y;
}
`)
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_a_definition_that_is_a_typedef :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "typedef int f(void) { return 0; }\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "may only be 'extern' or 'static'"))
}

@(test)
sema_reports_an_incomplete_return_type :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "struct s f(void) { }\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the return type of a definition must be complete"))
}

@(test)
sema_reports_an_incomplete_parameter :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "struct s;\nint f(struct s a) { return 0; }\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a parameter of a definition must be complete"))
}

@(test)
sema_reports_the_address_of_a_bit_field :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// A bit-field has no address of its own (6.5.3.2).
	report, ok := check_source(&f, "struct s { int a : 3; };\nint main(void) { struct s v; int *p = &v.a; return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a bit-field has no address"))
}

@(test)
sema_allows_the_address_of_an_ordinary_member :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "struct s { int a : 3; int b; };\nint main(void) { struct s v; int *p = &v.b; struct s *q = &v; return p == &q->b; }\n")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_restrict_on_something_that_is_not_a_pointer :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// "restrict" may only qualify a pointer type (6.7.3p2).
	report, ok := check_source(&f, "int main(void) { restrict int n = 1; return n; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "'restrict' may only qualify a pointer"))
}

@(test)
sema_allows_restrict_on_a_pointer :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, "int f(int *restrict a, int *restrict b) { return *a + *b; }\nint main(void) { int x = 1, y = 2; return f(&x, &y); }\n")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_two_type_keywords :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// A declaration names one type, "long" at most twice, and "short" once (6.7.2p2).
	for source in ([?]string{
		"int double x;\nint main(void) { return 0; }\n",
		"long long long x;\nint main(void) { return 0; }\n",
		"short short x;\nint main(void) { return 0; }\n",
	}) {
		report, ok := check_source(&f, source)
		defer delete(report)
		testing.expectf(t, !ok, "accepted: %s", source)
	}
}

@(test)
sema_allows_every_legal_type_keyword_list :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	report, ok := check_source(&f, `unsigned long long int a;
signed short int b;
long double c;
int d;
char e;
_Bool g;
int main(void) { return (int)(a + b + c + d + e + g); }
`)
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

@(test)
sema_reports_type_specifiers_that_name_no_type :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// Every one of these is a list of type specifiers that names no type, and
	// each is a constraint violation of its own (6.7.2p2).
	cases := []struct {
		source: string,
		report: string,
	}{
		{"int double x;", "a type cannot be more than one of void, _Bool, char, int, float and double"},
		{"long long long x;", "'long' may appear at most twice in a type"},
		{"short short x;", "'short' may appear only once in a type"},
		{"unsigned unsigned x;", "'unsigned' may appear only once in a type"},
		{"signed signed x;", "'signed' may appear only once in a type"},
		{"long float x;", "'long' cannot be used with the other type specifiers here"},
		{"long short x;", "'short' and 'long' cannot be used together"},
	}
	for one in cases {
		report, ok := check_source(&f, one.source)
		testing.expectf(t, !ok, "%s was accepted", one.source)
		testing.expectf(t, strings.contains(report, one.report), "%s: %s", one.source, report)
		delete(report)
		parse_fixture_destroy(&f)
	}
	// And the combinations that are types stay accepted.
	accepted := []string{"long double x;", "long long int x;", "unsigned long long x;", "signed char x;", "long double _Complex x;"}
	for source in accepted {
		report, ok := check_source(&f, source)
		testing.expectf(t, ok, "%s was rejected: %s", source, report)
		delete(report)
		parse_fixture_destroy(&f)
	}
}

@(test)
sema_alignas_takes_the_strictest_specifier :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// More than one alignment specifier is allowed, and the object or member gets
	// the strictest of them (6.7.5p5).
	report, ok := check_source(&f, `struct s { char c; _Alignas(8) _Alignas(32) int v; };
_Static_assert(_Alignof(struct s) == 32, "the strictest alignment is the one the member asked for");
_Static_assert(sizeof(struct s) == 64, "the member starts at 32 and the record is padded to 64");
int main(void) { return 0; }
`)
	defer delete(report)
	testing.expectf(t, ok, "%s", report)
}

@(test)
sema_reports_the_address_of_a_register_object :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// An object declared register is kept where the machine likes, so it has no
	// address to give, and neither has a member of one (6.5.3.2p1).
	report, ok := check_source(&f, "int main(void) { register int r = 1; int *p = &r; return *p; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the address of an object declared register cannot be taken"))
	parse_fixture_destroy(&f)
	report2, ok2 := check_source(&f, "struct S { int a; };\nint main(void) { register struct S s; int *p = &s.a; return *p; }\n")
	defer delete(report2)
	testing.expect(t, !ok2)
	testing.expect(t, strings.contains(report2, "the address of an object declared register cannot be taken"))
	// The object itself is still usable.
	parse_fixture_destroy(&f)
	report3, ok3 := check_source(&f, "int main(void) { register int r = 1; return r; }\n")
	defer delete(report3)
	testing.expectf(t, ok3, "%s", report3)
}

@(test)
sema_register_array_decays_only_where_it_may :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// An array declared register has no address to decay to when its value is
	// taken, but indexing it needs none, so that stays allowed (6.5.3.2p1).
	report, ok := check_source(&f, "int main(void) { register int a[2]; int *p = a; return *p; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the address of an object declared register cannot be taken"))
	parse_fixture_destroy(&f)
	report2, ok2 := check_source(&f, "int main(void) { register int a[2]; a[0] = 1; return a[0]; }\n")
	defer delete(report2)
	testing.expectf(t, ok2, "%s", report2)
}

@(test)
sema_reports_subtracting_incompatible_pointers :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// The difference is counted in elements, so both pointers have to point at
	// compatible types (6.5.6p3).
	report, ok := check_source(&f, "int main(void) { int a[2]; char *c = 0; return (int)(c - a); }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "the two pointers of a subtraction must point at compatible types"))
	parse_fixture_destroy(&f)
	// Pointers to the same type, and a void pointer with any object pointer, stay
	// accepted.
	report2, ok2 := check_source(&f, "int main(void) { int a[2]; int *p = a; void *v = p; return (int)(p - a) + (int)(v - v); }\n")
	defer delete(report2)
	testing.expectf(t, ok2, "%s", report2)
}

@(test)
sema_declares_the_function_name :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// __func__ is declared inside every function definition, as a static array of
	// const char holding the function's name (6.4.2.2), so writing to it is an
	// error and its size is the name plus the null.
	report, ok := check_source(&f, `int main(void) {
	_Static_assert(sizeof(__func__) == 5, "main is four characters and a null");
	return 0;
}
`)
	defer delete(report)
	testing.expectf(t, ok, "%s", report)
	parse_fixture_destroy(&f)
	report2, ok2 := check_source(&f, "int main(void) { __func__[0] = 'x'; return 0; }\n")
	defer delete(report2)
	testing.expect(t, !ok2)
	testing.expect(t, strings.contains(report2, "const"))
}

@(test)
sema_sizeof_is_a_constant_expression :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// "sizeof(x)" of an object is an integer constant expression, so it stands in a
	// static assertion and in an array bound, where the operand has not been checked
	// as part of a statement yet (6.5.3.4, 6.6).
	report, ok := check_source(&f, `int counter;
int table[sizeof(counter)];
int main(void) {
	int local;
	_Static_assert(sizeof(local) == 4, "an int is four bytes");
	_Static_assert(sizeof(table) == 16, "four ints are sixteen bytes");
	return 0;
}
`)
	defer delete(report)
	testing.expectf(t, ok, "%s", report)
}

@(test)
sema_reports_an_incomplete_static_tentative_definition :: proc(t: ^testing.T) {
	f: ParseFixture
	defer parse_fixture_destroy(&f)
	// A tentative definition with internal linkage may not have an incomplete type,
	// since nothing later can complete it (6.9.2p3).
	report, ok := check_source(&f, "static int a[];\nint main(void) { return 0; }\n")
	defer delete(report)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(report, "a static object declared without a value must have a complete type"))
	parse_fixture_destroy(&f)
	// A value completes it, and an external one is completed by another declaration.
	report2, ok2 := check_source(&f, "static int a[] = {1, 2};\nint b[];\nint b[2];\nint main(void) { return a[0] + b[0]; }\n")
	defer delete(report2)
	testing.expectf(t, ok2, "%s", report2)
}
