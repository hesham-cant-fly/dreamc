package unit

import "core:fmt"
import "core:testing"
import dreamc "dreamc:."

@(test)
string_same_text_same_id :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.pool_intern_string(&pool, "hello")
	// A different buffer with the same contents.
	bytes := []u8{'h', 'e', 'l', 'l', 'o'}
	b := dreamc.pool_intern_string(&pool, string(bytes))
	testing.expect_value(t, a, b)
	testing.expect(t, a != dreamc.NULL_STRING)
}

@(test)
string_different_text_different_id :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.pool_intern_string(&pool, "foo")
	b := dreamc.pool_intern_string(&pool, "bar")
	c := dreamc.pool_intern_string(&pool, "Foo")
	testing.expect(t, a != b)
	testing.expect(t, a != c)
	testing.expect(t, b != c)
}

@(test)
string_null_is_the_largest_id_and_reads_as_empty :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	testing.expect_value(t, dreamc.NULL_STRING, dreamc.StringId(max(u32)))
	testing.expect_value(t, dreamc.NULL_CONST, dreamc.ConstId(max(u32)))
	testing.expect_value(t, dreamc.pool_string(&pool, dreamc.NULL_STRING), "")
	// The empty string is a normal string with its own id, not NULL_STRING.
	empty := dreamc.pool_intern_string(&pool, "")
	testing.expect(t, empty != dreamc.NULL_STRING)
	testing.expect_value(t, dreamc.pool_intern_string(&pool, ""), empty)
	testing.expect_value(t, dreamc.pool_string(&pool, empty), "")
}

@(test)
string_roundtrip :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	id := dreamc.pool_intern_string(&pool, "identifier_1")
	testing.expect_value(t, dreamc.pool_string(&pool, id), "identifier_1")
}

@(test)
string_ids_stay_valid_after_growth :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	first := dreamc.pool_intern_string(&pool, "first")
	ids: [500]dreamc.StringId
	for i in 0 ..< len(ids) {
		ids[i] = dreamc.pool_intern_string(&pool, fmt.tprintf("name_%d", i))
	}
	testing.expect_value(t, dreamc.pool_string(&pool, first), "first")
	testing.expect_value(t, dreamc.pool_intern_string(&pool, "first"), first)
	for i in 0 ..< len(ids) {
		name := fmt.tprintf("name_%d", i)
		testing.expect_value(t, dreamc.pool_string(&pool, ids[i]), name)
		testing.expect_value(t, dreamc.pool_intern_string(&pool, name), ids[i])
	}
}

@(test)
string_pool_copies_input :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	buffer := []u8{'a', 'b', 'c'}
	id := dreamc.pool_intern_string(&pool, string(buffer))
	buffer[0] = 'x'
	testing.expect_value(t, dreamc.pool_string(&pool, id), "abc")
}

@(test)
const_int_same_value_same_id :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.pool_add_int(&pool, dreamc.TYPE_INT, 42)
	b := dreamc.pool_add_int(&pool, dreamc.TYPE_INT, 42)
	c := dreamc.pool_add_int(&pool, dreamc.TYPE_INT, 43)
	testing.expect_value(t, a, b)
	testing.expect(t, a != c)
	testing.expect(t, a != dreamc.NULL_CONST)
	testing.expect_value(t, dreamc.pool_const_int(&pool, a), 42)
}

@(test)
const_type_is_part_of_identity :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	as_int := dreamc.pool_add_int(&pool, dreamc.TYPE_INT, 42)
	as_long := dreamc.pool_add_int(&pool, dreamc.TYPE_LONG, 42)
	testing.expect(t, as_int != as_long)
	testing.expect_value(t, dreamc.pool_const(&pool, as_long).type, dreamc.TYPE_LONG)
}

@(test)
const_negative_and_unsigned :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	neg := dreamc.pool_add_int(&pool, dreamc.TYPE_INT, -7)
	testing.expect_value(t, dreamc.pool_const_int(&pool, neg), -7)

	big := dreamc.pool_add_uint(&pool, dreamc.TYPE_ULLONG, max(u64))
	testing.expect_value(t, dreamc.pool_const_uint(&pool, big), max(u64))
	// The same bits as a signed -1 are the same constant.
	same := dreamc.pool_add_int(&pool, dreamc.TYPE_ULLONG, -1)
	testing.expect_value(t, big, same)
}

@(test)
const_float :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.pool_add_float(&pool, dreamc.TYPE_DOUBLE, 1.5)
	b := dreamc.pool_add_float(&pool, dreamc.TYPE_DOUBLE, 1.5)
	c := dreamc.pool_add_float(&pool, dreamc.TYPE_FLOAT, 1.5)
	testing.expect_value(t, a, b)
	testing.expect(t, a != c)
	testing.expect_value(t, dreamc.pool_const_float(&pool, a), 1.5)
}

@(test)
const_float_keyed_by_bits :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	positive := dreamc.pool_add_float(&pool, dreamc.TYPE_DOUBLE, 0.0)
	negative := dreamc.pool_add_float(&pool, dreamc.TYPE_DOUBLE, -0.0)
	testing.expect(t, positive != negative)
}

@(test)
const_string_is_interned :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.pool_add_string(&pool, dreamc.TYPE_CHAR, "hi")
	b := dreamc.pool_add_string(&pool, dreamc.TYPE_CHAR, "hi")
	c := dreamc.pool_add_string(&pool, dreamc.TYPE_CHAR, "ho")
	testing.expect_value(t, a, b)
	testing.expect(t, a != c)
	testing.expect_value(t, dreamc.pool_const_string(&pool, a), "hi")
	// The text went through the string table as well.
	testing.expect_value(
		t,
		dreamc.pool_intern_string(&pool, "hi"),
		dreamc.StringId(dreamc.pool_const(&pool, a).bits),
	)
}

@(test)
const_kinds_do_not_collide :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	// Same type and same bits, different kind.
	as_int := dreamc.pool_intern_const(&pool, {kind = .Int, type = dreamc.TYPE_INT, bits = 1})
	as_float := dreamc.pool_intern_const(&pool, {kind = .Float, type = dreamc.TYPE_INT, bits = 1})
	testing.expect(t, as_int != as_float)
}

@(test)
pool_owns_types :: proc(t: ^testing.T) {
	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	a := dreamc.types_add_pointer(&pool.types, dreamc.TYPE_INT)
	b := dreamc.types_add_pointer(&pool.types, dreamc.TYPE_INT)
	testing.expect_value(t, a, b)
}
