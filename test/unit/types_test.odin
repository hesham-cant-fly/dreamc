package unit

import "core:testing"
import dreamc "dreamc:."

// A pool and a few types most tests need.
Fixture :: struct {
	pool: dreamc.Pool,
}

fixture_init :: proc(f: ^Fixture) {
	dreamc.pool_init(&f.pool)
}

fixture_destroy :: proc(f: ^Fixture) {
	dreamc.pool_destroy(&f.pool)
}

name :: proc(f: ^Fixture, s: string) -> dreamc.StringId {
	return dreamc.pool_intern_string(&f.pool, s)
}

@(test)
builtins_have_fixed_ids :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	testing.expect_value(t, dreamc.types_get(types, dreamc.TYPE_VOID).data, dreamc.VoidType{})
	testing.expect_value(t, dreamc.types_get(types, dreamc.TYPE_BOOL).data, dreamc.BoolType{})
	testing.expect_value(
		t,
		dreamc.types_get(types, dreamc.TYPE_INT).data,
		dreamc.IntType{kind = .Int, is_signed = true},
	)
	testing.expect_value(
		t,
		dreamc.types_get(types, dreamc.TYPE_ULONG).data,
		dreamc.IntType{kind = .Long},
	)
	testing.expect_value(
		t,
		dreamc.types_get(types, dreamc.TYPE_CHAR).data,
		dreamc.IntType{kind = .Char, is_signed = true, is_plain_char = true},
	)
	testing.expect_value(t, dreamc.types_get(types, dreamc.TYPE_DOUBLE).data, dreamc.FloatType{kind = .Double})
	testing.expect_value(
		t,
		dreamc.types_get(types, dreamc.TYPE_COMPLEX_FLOAT).data,
		dreamc.ComplexType{kind = .Float},
	)
}

@(test)
plain_signed_unsigned_char_are_distinct :: proc(t: ^testing.T) {
	testing.expect(t, dreamc.TYPE_CHAR != dreamc.TYPE_SCHAR)
	testing.expect(t, dreamc.TYPE_CHAR != dreamc.TYPE_UCHAR)
	testing.expect(t, dreamc.TYPE_SCHAR != dreamc.TYPE_UCHAR)
}

@(test)
interning_a_builtin_returns_its_id :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	testing.expect_value(
		t,
		dreamc.types_intern(types, dreamc.IntType{kind = .Int, is_signed = true}),
		dreamc.TYPE_INT,
	)
	testing.expect_value(t, dreamc.types_intern(types, dreamc.VoidType{}), dreamc.TYPE_VOID)
}

@(test)
null_type_is_not_a_real_type :: proc(t: ^testing.T) {
	testing.expect_value(t, dreamc.TYPE_NONE, dreamc.TypeId(max(u32)))
	testing.expect_value(t, dreamc.TYPE_VOID, dreamc.TypeId(0)) // ids are real indices from 0
	testing.expect(t, dreamc.TYPE_COMPLEX_LDOUBLE != dreamc.TYPE_NONE)
}

@(test)
pointer_is_interned :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	b := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	c := dreamc.types_add_pointer(types, dreamc.TYPE_CHAR)
	testing.expect_value(t, a, b)
	testing.expect(t, a != c)
	// Nested.
	testing.expect_value(
		t,
		dreamc.types_add_pointer(types, a),
		dreamc.types_add_pointer(types, b),
	)
}

@(test)
qualified_types_are_distinct_and_interned :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	const_int := dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const})
	testing.expect(t, const_int != dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const}), const_int)
	testing.expect_value(t, dreamc.types_get(types, const_int).qualifiers, dreamc.TypeQualifiers{.Const})
	testing.expect_value(t, dreamc.types_get(types, const_int).data, dreamc.types_get(types, dreamc.TYPE_INT).data)

	// Adding a qualifier already present changes nothing.
	testing.expect_value(t, dreamc.types_qualified(types, const_int, {.Const}), const_int)
	// Order does not matter.
	cv1 := dreamc.types_qualified(types, const_int, {.Volatile})
	cv2 := dreamc.types_qualified(types, dreamc.types_qualified(types, dreamc.TYPE_INT, {.Volatile}), {.Const})
	testing.expect_value(t, cv1, cv2)
}

@(test)
unqualified_removes_qualifiers :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	cv := dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const, .Volatile})
	testing.expect_value(t, dreamc.types_unqualified(types, cv), dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.types_unqualified(types, dreamc.TYPE_INT), dreamc.TYPE_INT)
}

@(test)
pointer_qualifiers_are_on_the_pointer :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	// int *const versus const int *.
	const_pointer := dreamc.types_add_pointer(types, dreamc.TYPE_INT, {.Const})
	pointer_to_const := dreamc.types_add_pointer(types, dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const}))
	plain := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	testing.expect(t, const_pointer != pointer_to_const)
	testing.expect(t, const_pointer != plain)
	testing.expect(t, pointer_to_const != plain)
}

@(test)
array_is_interned_by_element_and_count :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_array(types, dreamc.TYPE_INT, 4)
	testing.expect_value(t, dreamc.types_add_array(types, dreamc.TYPE_INT, 4), a)
	testing.expect(t, dreamc.types_add_array(types, dreamc.TYPE_INT, 5) != a)
	testing.expect(t, dreamc.types_add_array(types, dreamc.TYPE_CHAR, 4) != a)

	incomplete := dreamc.types_add_incomplete_array(types, dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.types_add_incomplete_array(types, dreamc.TYPE_INT), incomplete)
	testing.expect(t, incomplete != a)
}

@(test)
variable_arrays_are_always_distinct :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_variable_array(types, dreamc.TYPE_INT)
	b := dreamc.types_add_variable_array(types, dreamc.TYPE_INT)
	testing.expect(t, a != b)
	testing.expect(t, a != dreamc.types_add_incomplete_array(types, dreamc.TYPE_INT))
}

@(test)
function_is_interned_by_contents :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	int_pointer := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	a := dreamc.types_add_function(types, dreamc.TYPE_VOID, {int_pointer, dreamc.TYPE_DOUBLE})
	lists_before := len(types.lists)
	types_before := len(types.types)
	b := dreamc.types_add_function(types, dreamc.TYPE_VOID, {int_pointer, dreamc.TYPE_DOUBLE})
	testing.expect_value(t, a, b)
	// The duplicate was not added and its parameters were dropped again.
	testing.expect_value(t, len(types.types), types_before)
	testing.expect_value(t, len(types.lists), lists_before)
}

@(test)
function_differences_make_new_types :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	base := dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_INT, dreamc.TYPE_INT})
	testing.expect(t, dreamc.types_add_function(types, dreamc.TYPE_LONG, {dreamc.TYPE_INT, dreamc.TYPE_INT}) != base)
	testing.expect(t, dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_INT}) != base)
	testing.expect(t, dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_INT, dreamc.TYPE_LONG}) != base)
	testing.expect(t, dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_LONG, dreamc.TYPE_INT}) != base)
	testing.expect(
		t,
		dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_INT, dreamc.TYPE_INT}, is_variadic = true) != base,
	)
	testing.expect(
		t,
		dreamc.types_add_function(types, dreamc.TYPE_INT, {dreamc.TYPE_INT, dreamc.TYPE_INT}, has_prototype = false) != base,
	)
}

@(test)
function_params_roundtrip :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	id := dreamc.types_add_function(types, dreamc.TYPE_VOID, {dreamc.TYPE_INT, dreamc.TYPE_CHAR, dreamc.TYPE_DOUBLE}, true)
	function := dreamc.types_get(types, id).data.(dreamc.FunctionType)
	params := dreamc.types_params(types, function)
	testing.expect_value(t, len(params), 3)
	testing.expect_value(t, params[0], dreamc.TYPE_INT)
	testing.expect_value(t, params[1], dreamc.TYPE_CHAR)
	testing.expect_value(t, params[2], dreamc.TYPE_DOUBLE)
	testing.expect_value(t, function.result, dreamc.TYPE_VOID)
	testing.expect(t, function.is_variadic)
	testing.expect(t, function.has_prototype)
}

@(test)
function_without_params :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	id := dreamc.types_add_function(types, dreamc.TYPE_INT, {})
	function := dreamc.types_get(types, id).data.(dreamc.FunctionType)
	testing.expect_value(t, len(dreamc.types_params(types, function)), 0)
}

@(test)
atomic_is_interned :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_atomic(types, dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.types_add_atomic(types, dreamc.TYPE_INT), a)
	testing.expect(t, a != dreamc.types_add_atomic(types, dreamc.TYPE_LONG))
	testing.expect(t, a != dreamc.TYPE_INT)
}

@(test)
records_are_nominal :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_record(types, .Struct, name(&f, "point"))
	b := dreamc.types_add_record(types, .Struct, name(&f, "point"))
	u := dreamc.types_add_record(types, .Union, name(&f, "point"))
	testing.expect(t, a != b)
	testing.expect(t, a != u)
}

@(test)
record_completion :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	id := dreamc.types_add_record(types, .Struct, name(&f, "point"))
	testing.expect(t, !dreamc.type_is_complete(types, id))

	dreamc.types_complete_record(
		types,
		id,
		{
			{name = name(&f, "x"), type = dreamc.TYPE_INT, bit_width = -1},
			{name = name(&f, "y"), type = dreamc.TYPE_INT, bit_width = -1},
			{name = name(&f, "flag"), type = dreamc.TYPE_UINT, bit_width = 3},
		},
	)
	testing.expect(t, dreamc.type_is_complete(types, id))

	record := dreamc.types_get(types, id).data.(dreamc.RecordType)
	fields := dreamc.types_fields(types, record)
	testing.expect_value(t, len(fields), 3)
	testing.expect_value(t, dreamc.pool_string(&f.pool, fields[0].name), "x")
	testing.expect_value(t, fields[1].type, dreamc.TYPE_INT)
	testing.expect_value(t, fields[2].bit_width, 3)
	testing.expect_value(t, dreamc.types_record(types, record).kind, dreamc.RecordKind.Struct)
	testing.expect_value(t, dreamc.pool_string(&f.pool, dreamc.types_record(types, record).name), "point")
}

@(test)
qualified_record_shares_body_with_unqualified :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	plain := dreamc.types_add_record(types, .Struct, name(&f, "node"))
	const_node := dreamc.types_qualified(types, plain, {.Const})
	testing.expect(t, const_node != plain)
	testing.expect(t, !dreamc.type_is_complete(types, const_node))

	// Completing the plain one completes the qualified one too.
	dreamc.types_complete_record(types, plain, {{name = name(&f, "value"), type = dreamc.TYPE_INT, bit_width = -1}})
	testing.expect(t, dreamc.type_is_complete(types, const_node))
	testing.expect_value(t, dreamc.types_unqualified(types, const_node), plain)
}

@(test)
two_records_have_separate_fields :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.types_add_record(types, .Struct, name(&f, "a"))
	b := dreamc.types_add_record(types, .Struct, name(&f, "b"))
	dreamc.types_complete_record(types, a, {{name = name(&f, "p"), type = dreamc.TYPE_INT, bit_width = -1}})
	dreamc.types_complete_record(
		types,
		b,
		{
			{name = name(&f, "q"), type = dreamc.TYPE_CHAR, bit_width = -1},
			{name = name(&f, "r"), type = dreamc.TYPE_CHAR, bit_width = -1},
		},
	)
	fields_a := dreamc.types_fields(types, dreamc.types_get(types, a).data.(dreamc.RecordType))
	fields_b := dreamc.types_fields(types, dreamc.types_get(types, b).data.(dreamc.RecordType))
	testing.expect_value(t, len(fields_a), 1)
	testing.expect_value(t, len(fields_b), 2)
	testing.expect_value(t, fields_a[0].type, dreamc.TYPE_INT)
	testing.expect_value(t, fields_b[1].type, dreamc.TYPE_CHAR)
}

@(test)
enums_are_nominal_and_complete :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	enumerators := []dreamc.EnumConstant{{name = name(&f, "Red"), value = 0}, {name = name(&f, "Blue"), value = 5}}
	a := dreamc.types_add_enum(types, name(&f, "color"), dreamc.TYPE_UINT, enumerators)
	b := dreamc.types_add_enum(types, name(&f, "color"), dreamc.TYPE_UINT, enumerators)
	testing.expect(t, a != b)
	testing.expect(t, dreamc.type_is_complete(types, a))

	e := dreamc.types_get(types, a).data.(dreamc.EnumeratedType)
	got := dreamc.types_enumerators(types, e)
	testing.expect_value(t, len(got), 2)
	testing.expect_value(t, dreamc.pool_string(&f.pool, got[1].name), "Blue")
	testing.expect_value(t, got[1].value, 5)
	testing.expect_value(t, dreamc.types_enum(types, e).underlying, dreamc.TYPE_UINT)
}

@(test)
type_equal_compares_structurally :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	a := dreamc.Type{data = dreamc.PointerType{pointee = dreamc.TYPE_INT}}
	b := dreamc.Type{data = dreamc.PointerType{pointee = dreamc.TYPE_INT}}
	c := dreamc.Type{data = dreamc.PointerType{pointee = dreamc.TYPE_CHAR}}
	d := dreamc.Type{qualifiers = {.Const}, data = dreamc.PointerType{pointee = dreamc.TYPE_INT}}
	e := dreamc.Type{data = dreamc.ArrayType{element = dreamc.TYPE_INT, kind = .Fixed, count = 1}}
	testing.expect(t, dreamc.type_equal(types, a, b))
	testing.expect(t, !dreamc.type_equal(types, a, c))
	testing.expect(t, !dreamc.type_equal(types, a, d))
	testing.expect(t, !dreamc.type_equal(types, a, e))
}

@(test)
type_equal_functions_compare_params_by_content :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	// Build the parameter lists by hand so their ranges differ.
	append(&types.lists, dreamc.TYPE_INT, dreamc.TYPE_CHAR, dreamc.TYPE_INT, dreamc.TYPE_CHAR, dreamc.TYPE_LONG)
	a := dreamc.Type{data = dreamc.FunctionType{result = dreamc.TYPE_VOID, params = {0, 2}, has_prototype = true}}
	b := dreamc.Type{data = dreamc.FunctionType{result = dreamc.TYPE_VOID, params = {2, 2}, has_prototype = true}}
	c := dreamc.Type{data = dreamc.FunctionType{result = dreamc.TYPE_VOID, params = {3, 2}, has_prototype = true}}
	testing.expect(t, dreamc.type_equal(types, a, b))
	testing.expect(t, !dreamc.type_equal(types, a, c))
}

@(test)
classification_predicates :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	pointer := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	array := dreamc.types_add_array(types, dreamc.TYPE_INT, 2)
	function := dreamc.types_add_function(types, dreamc.TYPE_VOID, {})
	record := dreamc.types_add_record(types, .Struct, name(&f, "s"))
	enumeration := dreamc.types_add_enum(types, dreamc.NULL_STRING, dreamc.TYPE_INT, {})

	testing.expect(t, dreamc.type_is_integer(types, dreamc.TYPE_INT))
	testing.expect(t, dreamc.type_is_integer(types, dreamc.TYPE_BOOL))
	testing.expect(t, dreamc.type_is_integer(types, dreamc.TYPE_CHAR))
	testing.expect(t, dreamc.type_is_integer(types, enumeration))
	testing.expect(t, !dreamc.type_is_integer(types, dreamc.TYPE_DOUBLE))
	testing.expect(t, !dreamc.type_is_integer(types, pointer))

	testing.expect(t, dreamc.type_is_floating(types, dreamc.TYPE_FLOAT))
	testing.expect(t, !dreamc.type_is_floating(types, dreamc.TYPE_COMPLEX_FLOAT))
	testing.expect(t, !dreamc.type_is_floating(types, dreamc.TYPE_INT))

	testing.expect(t, dreamc.type_is_arithmetic(types, dreamc.TYPE_LLONG))
	testing.expect(t, dreamc.type_is_arithmetic(types, dreamc.TYPE_LDOUBLE))
	testing.expect(t, dreamc.type_is_arithmetic(types, dreamc.TYPE_COMPLEX_DOUBLE))
	testing.expect(t, !dreamc.type_is_arithmetic(types, pointer))
	testing.expect(t, !dreamc.type_is_arithmetic(types, record))

	testing.expect(t, dreamc.type_is_scalar(types, pointer))
	testing.expect(t, dreamc.type_is_scalar(types, dreamc.TYPE_INT))
	testing.expect(t, !dreamc.type_is_scalar(types, array))
	testing.expect(t, !dreamc.type_is_scalar(types, record))
	testing.expect(t, !dreamc.type_is_scalar(types, function))
	testing.expect(t, !dreamc.type_is_scalar(types, dreamc.TYPE_VOID))

	testing.expect(t, dreamc.type_is_pointer(types, pointer))
	testing.expect(t, !dreamc.type_is_pointer(types, array))
	testing.expect(t, dreamc.type_is_function(types, function))
	testing.expect(t, !dreamc.type_is_function(types, pointer))
}

@(test)
completeness :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	testing.expect(t, dreamc.type_is_complete(types, dreamc.TYPE_INT))
	testing.expect(t, dreamc.type_is_complete(types, dreamc.types_add_pointer(types, dreamc.TYPE_VOID)))
	testing.expect(t, dreamc.type_is_complete(types, dreamc.types_add_array(types, dreamc.TYPE_INT, 3)))
	testing.expect(t, !dreamc.type_is_complete(types, dreamc.TYPE_VOID))
	testing.expect(t, !dreamc.type_is_complete(types, dreamc.types_add_incomplete_array(types, dreamc.TYPE_INT)))
	testing.expect(t, dreamc.type_is_complete(types, dreamc.types_add_variable_array(types, dreamc.TYPE_INT)))
	testing.expect(t, !dreamc.type_is_complete(types, dreamc.types_add_record(types, .Union, name(&f, "u"))))
}

@(test)
decay :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	int_pointer := dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	array := dreamc.types_add_array(types, dreamc.TYPE_INT, 4)
	function := dreamc.types_add_function(types, dreamc.TYPE_INT, {})
	atomic := dreamc.types_add_atomic(types, dreamc.TYPE_LONG)

	testing.expect_value(t, dreamc.type_decay(types, array), int_pointer)
	testing.expect_value(t, dreamc.type_decay(types, function), dreamc.types_add_pointer(types, function))
	testing.expect_value(t, dreamc.type_decay(types, atomic), dreamc.TYPE_LONG)
	testing.expect_value(t, dreamc.type_decay(types, dreamc.TYPE_INT), dreamc.TYPE_INT)
	testing.expect_value(t, dreamc.type_decay(types, int_pointer), int_pointer)
}

@(test)
same_unqualified :: proc(t: ^testing.T) {
	f: Fixture
	fixture_init(&f)
	defer fixture_destroy(&f)
	types := &f.pool.types

	const_int := dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const})
	testing.expect(t, dreamc.type_same_unqualified(types, const_int, dreamc.TYPE_INT))
	testing.expect(t, !dreamc.type_same_unqualified(types, const_int, dreamc.TYPE_UINT))
}

// Context for the conversion tests.
Conv :: struct {
	f:         Fixture,
	int_ptr:   dreamc.TypeId, // int *
	cint_ptr:  dreamc.TypeId, // const int *
	void_ptr:  dreamc.TypeId, // void *
	char_ptr:  dreamc.TypeId, // char *
	int_ptrptr: dreamc.TypeId, // int **
	cint_ptrptr: dreamc.TypeId, // const int **
	array:     dreamc.TypeId, // int[4]
	function:  dreamc.TypeId, // int (void)
	func_ptr:  dreamc.TypeId, // int (*)(void)
	record_a:  dreamc.TypeId, // struct a
	record_b:  dreamc.TypeId, // struct b
	const_a:   dreamc.TypeId, // const struct a
	enumeration: dreamc.TypeId,
}

conv_init :: proc(c: ^Conv) {
	fixture_init(&c.f)
	types := &c.f.pool.types
	const_int := dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const})
	c.int_ptr = dreamc.types_add_pointer(types, dreamc.TYPE_INT)
	c.cint_ptr = dreamc.types_add_pointer(types, const_int)
	c.void_ptr = dreamc.types_add_pointer(types, dreamc.TYPE_VOID)
	c.char_ptr = dreamc.types_add_pointer(types, dreamc.TYPE_CHAR)
	c.int_ptrptr = dreamc.types_add_pointer(types, c.int_ptr)
	c.cint_ptrptr = dreamc.types_add_pointer(types, c.cint_ptr)
	c.array = dreamc.types_add_array(types, dreamc.TYPE_INT, 4)
	c.function = dreamc.types_add_function(types, dreamc.TYPE_INT, {})
	c.func_ptr = dreamc.types_add_pointer(types, c.function)
	c.record_a = dreamc.types_add_record(types, .Struct, name(&c.f, "a"))
	c.record_b = dreamc.types_add_record(types, .Struct, name(&c.f, "b"))
	c.const_a = dreamc.types_qualified(types, c.record_a, {.Const})
	c.enumeration = dreamc.types_add_enum(types, dreamc.NULL_STRING, dreamc.TYPE_INT, {})
}

conv_destroy :: proc(c: ^Conv) {
	fixture_destroy(&c.f)
}

@(test)
coerce_arithmetic :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_INT, dreamc.TYPE_DOUBLE))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_DOUBLE, dreamc.TYPE_CHAR))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_CHAR, dreamc.TYPE_ULLONG))
	testing.expect(t, dreamc.type_can_coerce(types, c.enumeration, dreamc.TYPE_INT))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_INT, c.enumeration))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_BOOL, dreamc.TYPE_LONG))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_COMPLEX_DOUBLE, dreamc.TYPE_FLOAT))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_INT, dreamc.TYPE_COMPLEX_FLOAT))
}

@(test)
coerce_ignores_top_level_qualifiers :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	const_int := dreamc.types_qualified(types, dreamc.TYPE_INT, {.Const})
	testing.expect(t, dreamc.type_can_coerce(types, const_int, dreamc.TYPE_INT))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_INT, const_int))
}

@(test)
coerce_to_bool :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, c.int_ptr, dreamc.TYPE_BOOL))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_DOUBLE, dreamc.TYPE_BOOL))
	testing.expect(t, dreamc.type_can_coerce(types, c.array, dreamc.TYPE_BOOL))
	testing.expect(t, !dreamc.type_can_coerce(types, c.record_a, dreamc.TYPE_BOOL))
	testing.expect(t, !dreamc.type_can_coerce(types, dreamc.TYPE_VOID, dreamc.TYPE_BOOL))
}

@(test)
coerce_pointers :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, c.int_ptr, c.int_ptr))
	// Adding a qualifier is fine, dropping one is not.
	testing.expect(t, dreamc.type_can_coerce(types, c.int_ptr, c.cint_ptr))
	testing.expect(t, !dreamc.type_can_coerce(types, c.cint_ptr, c.int_ptr))
	// Unrelated pointees.
	testing.expect(t, !dreamc.type_can_coerce(types, c.int_ptr, c.char_ptr))
	// void * works both ways with object pointers.
	testing.expect(t, dreamc.type_can_coerce(types, c.int_ptr, c.void_ptr))
	testing.expect(t, dreamc.type_can_coerce(types, c.void_ptr, c.char_ptr))
	// But not when it would drop a qualifier.
	testing.expect(t, !dreamc.type_can_coerce(types, c.cint_ptr, c.void_ptr))
	// int ** to const int ** is a constraint violation in C.
	testing.expect(t, !dreamc.type_can_coerce(types, c.int_ptrptr, c.cint_ptrptr))
}

@(test)
coerce_function_pointers :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, c.function, c.func_ptr))
	testing.expect(t, dreamc.type_can_coerce(types, c.func_ptr, c.func_ptr))
	// A function pointer converts to and from void *, which gcc allows and lua
	// needs: lua_atpanic returns NULL from a function that hands one back.
	testing.expect(t, dreamc.type_can_coerce(types, c.func_ptr, c.void_ptr))
	testing.expect(t, dreamc.type_can_coerce(types, c.void_ptr, c.func_ptr))
	// It is still not a pointer to an object.
	testing.expect(t, !dreamc.type_can_coerce(types, c.func_ptr, c.int_ptr))
}

@(test)
coerce_array_decay :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, c.array, c.int_ptr))
	testing.expect(t, dreamc.type_can_coerce(types, c.array, c.cint_ptr))
	testing.expect(t, dreamc.type_can_coerce(types, c.array, c.void_ptr))
	testing.expect(t, !dreamc.type_can_coerce(types, c.array, c.char_ptr))
	// An array is not assignable to an array of its own type.
	testing.expect(t, !dreamc.type_can_coerce(types, c.int_ptr, c.array))
}

@(test)
coerce_integers_and_pointers_need_a_cast :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, !dreamc.type_can_coerce(types, dreamc.TYPE_INT, c.int_ptr))
	testing.expect(t, !dreamc.type_can_coerce(types, c.int_ptr, dreamc.TYPE_INT))
	testing.expect(t, !dreamc.type_can_coerce(types, dreamc.TYPE_DOUBLE, c.int_ptr))
}

@(test)
coerce_records_and_void :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_coerce(types, c.record_a, c.record_a))
	testing.expect(t, dreamc.type_can_coerce(types, c.record_a, c.const_a))
	testing.expect(t, dreamc.type_can_coerce(types, c.const_a, c.record_a))
	testing.expect(t, !dreamc.type_can_coerce(types, c.record_a, c.record_b))
	testing.expect(t, !dreamc.type_can_coerce(types, c.record_a, dreamc.TYPE_INT))
	testing.expect(t, !dreamc.type_can_coerce(types, dreamc.TYPE_INT, c.record_a))
	testing.expect(t, dreamc.type_can_coerce(types, dreamc.TYPE_VOID, dreamc.TYPE_VOID))
	testing.expect(t, !dreamc.type_can_coerce(types, dreamc.TYPE_VOID, dreamc.TYPE_INT))
}

@(test)
cast_to_void_always_works :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_INT, dreamc.TYPE_VOID))
	testing.expect(t, dreamc.type_can_cast(types, c.record_a, dreamc.TYPE_VOID))
	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_VOID, dreamc.TYPE_VOID))
}

@(test)
cast_scalars :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_DOUBLE, dreamc.TYPE_INT))
	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_INT, c.enumeration))
	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_LONG, dreamc.TYPE_BOOL))
	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_COMPLEX_FLOAT, dreamc.TYPE_DOUBLE))
	testing.expect(t, dreamc.type_can_cast(types, c.int_ptr, c.char_ptr))
	testing.expect(t, dreamc.type_can_cast(types, c.cint_ptr, c.int_ptr))
	testing.expect(t, dreamc.type_can_cast(types, c.int_ptr, dreamc.TYPE_LONG))
	testing.expect(t, dreamc.type_can_cast(types, dreamc.TYPE_INT, c.int_ptr))
}

@(test)
cast_floats_and_pointers_do_not_mix :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, !dreamc.type_can_cast(types, dreamc.TYPE_DOUBLE, c.int_ptr))
	testing.expect(t, !dreamc.type_can_cast(types, c.int_ptr, dreamc.TYPE_FLOAT))
	testing.expect(t, !dreamc.type_can_cast(types, dreamc.TYPE_COMPLEX_FLOAT, c.int_ptr))
}

@(test)
cast_decays_arrays_and_functions :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, dreamc.type_can_cast(types, c.array, dreamc.TYPE_LONG))
	testing.expect(t, dreamc.type_can_cast(types, c.array, c.char_ptr))
	testing.expect(t, dreamc.type_can_cast(types, c.function, c.int_ptr))
	// An array is not a valid cast target.
	testing.expect(t, !dreamc.type_can_cast(types, c.int_ptr, c.array))
}

@(test)
cast_records_are_rejected :: proc(t: ^testing.T) {
	c: Conv
	conv_init(&c)
	defer conv_destroy(&c)
	types := &c.f.pool.types

	testing.expect(t, !dreamc.type_can_cast(types, c.record_a, c.record_a))
	testing.expect(t, !dreamc.type_can_cast(types, c.record_a, c.record_b))
	testing.expect(t, !dreamc.type_can_cast(types, c.record_a, dreamc.TYPE_INT))
	testing.expect(t, !dreamc.type_can_cast(types, dreamc.TYPE_INT, c.record_a))
	testing.expect(t, !dreamc.type_can_cast(types, dreamc.TYPE_VOID, dreamc.TYPE_INT))
}
