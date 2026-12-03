package main

import "core:mem"
import "core:strings"

// General purpose intern pool. Strings, constants and types are stored once;
// asking for the same value again returns the same 32 bit id, so equality of
// ids is equality of values.
//
//   StringId   a string. NULL_STRING (the largest StringId) means "no string",
//              for example an anonymous struct. The empty string is a normal string.
//   ConstId    a constant: an integer, a float or a string literal, together
//              with its type. NULL_CONST (the largest ConstId) means "no constant".
//   TypeId     a C type, see types.odin. Lives in Pool.types.
//
// Ids from one Pool mean nothing in another.

StringId :: distinct u32

NULL_STRING :: StringId(max(u32))

ConstId :: distinct u32

NULL_CONST :: ConstId(max(u32))

ConstKind :: enum u32 {
	Int,
	Float,
	String,
}

// A constant value. Its fields are all fixed width with no padding, so the whole
// struct is used as the key of the interning table. Use pool_const_int,
// pool_const_float and pool_const_string to read the value back.
Constant :: struct {
	kind: ConstKind,
	// The C type of the constant, for example TYPE_INT or TYPE_ULONG.
	type: TypeId,
	// Int: the value (two's complement). Float: the bits of an f64.
	// String: the StringId.
	bits: u64,
}

Pool :: struct {
	// Index is the StringId. Each string is its own allocation, so the keys of
	// string_ids stay valid while the table grows.
	strings:    [dynamic]string,
	string_ids: map[string]StringId,
	constants:  [dynamic]Constant,
	const_ids:  map[Constant]ConstId,
	types:      Types,
	allocator:  mem.Allocator,
}

pool_init :: proc(pool: ^Pool, allocator := context.allocator) {
	pool.allocator = allocator
	pool.strings = make([dynamic]string, allocator)
	pool.string_ids = make(map[string]StringId, allocator)
	pool.constants = make([dynamic]Constant, allocator)
	pool.const_ids = make(map[Constant]ConstId, allocator)
	types_init(&pool.types, allocator)
}

pool_destroy :: proc(pool: ^Pool) {
	for s in pool.strings {
		delete(s, pool.allocator)
	}
	delete(pool.strings)
	delete(pool.string_ids)
	delete(pool.constants)
	delete(pool.const_ids)
	types_destroy(&pool.types)
	pool^ = {}
}

// ---------------------------------------------------------------------------
// Strings
// ---------------------------------------------------------------------------

// Returns the id of this string, copying it into the pool the first time. The
// caller keeps ownership of s.
pool_intern_string :: proc(pool: ^Pool, s: string) -> StringId {
	if id, ok := pool.string_ids[s]; ok {
		return id
	}
	stored, _ := strings.clone(s, pool.allocator)
	id := StringId(len(pool.strings))
	append(&pool.strings, stored)
	pool.string_ids[stored] = id
	return id
}

// The string for an id. It stays valid until the pool is destroyed. NULL_STRING
// gives the empty string.
pool_string :: proc(pool: ^Pool, id: StringId) -> string {
	if id == NULL_STRING {
		return ""
	}
	assert(int(id) < len(pool.strings))
	return pool.strings[id]
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

pool_intern_const :: proc(pool: ^Pool, c: Constant) -> ConstId {
	if id, ok := pool.const_ids[c]; ok {
		return id
	}
	id := ConstId(len(pool.constants))
	append(&pool.constants, c)
	pool.const_ids[c] = id
	return id
}

pool_add_int :: proc(pool: ^Pool, type: TypeId, value: i64) -> ConstId {
	return pool_intern_const(pool, Constant{kind = .Int, type = type, bits = u64(value)})
}

pool_add_uint :: proc(pool: ^Pool, type: TypeId, value: u64) -> ConstId {
	return pool_intern_const(pool, Constant{kind = .Int, type = type, bits = value})
}

// Floats are keyed by their bits, so 0.0 and -0.0 are different constants and a
// NaN only equals a NaN with the same bits.
pool_add_float :: proc(pool: ^Pool, type: TypeId, value: f64) -> ConstId {
	return pool_intern_const(pool, Constant{kind = .Float, type = type, bits = transmute(u64)value})
}

// A string literal constant. text is interned too.
pool_add_string :: proc(pool: ^Pool, type: TypeId, text: string) -> ConstId {
	id := pool_intern_string(pool, text)
	return pool_intern_const(pool, Constant{kind = .String, type = type, bits = u64(id)})
}

pool_const :: proc(pool: ^Pool, id: ConstId) -> Constant {
	assert(id != NULL_CONST && int(id) < len(pool.constants))
	return pool.constants[id]
}

pool_const_int :: proc(pool: ^Pool, id: ConstId) -> i64 {
	c := pool_const(pool, id)
	assert(c.kind == .Int)
	return i64(c.bits)
}

pool_const_uint :: proc(pool: ^Pool, id: ConstId) -> u64 {
	c := pool_const(pool, id)
	assert(c.kind == .Int)
	return c.bits
}

pool_const_float :: proc(pool: ^Pool, id: ConstId) -> f64 {
	c := pool_const(pool, id)
	assert(c.kind == .Float)
	return transmute(f64)c.bits
}

pool_const_string :: proc(pool: ^Pool, id: ConstId) -> string {
	c := pool_const(pool, id)
	assert(c.kind == .String)
	return pool_string(pool, StringId(c.bits))
}
