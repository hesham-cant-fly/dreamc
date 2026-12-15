package main

import "llvm"

// Array indexing and member access, and bit-fields, which are the one kind of
// object that is not read or written as a whole: a bit-field lives in the bits
// of a storage unit, so reading one shifts and masks the unit and writing one
// puts the bits back into it.

// llvm_index_address is the address of the element an index selects. An array is
// stepped through as an array; a pointer is stepped through as a pointer to its
// element, which is the same thing once the array has decayed.
llvm_index_address :: proc(l: ^Llvm, node: NodeId, expression: IndexExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	array_type := l.c.ast.nodes[expression.array].type
	element := llvm_element_type(types, array_type)
	index := llvm_value(l, expression.index)
	index_64 := llvm_convert(l, index, l.c.ast.nodes[expression.index].type, TYPE_LLONG)
	if type_is_array(types, array_type) && !llvm_is_vla_type(types, array_type) {
		base := llvm_address(l, expression.array)
		zero := llvm.LLVMConstInt(llvm_type(l, TYPE_LLONG), 0, 0)
		indices := [2]llvm.LLVMValueRef{zero, index_64}
		return llvm.LLVMBuildGEP2(l.builder, llvm_type(l, array_type), base, raw_data(indices[:]), 2, "")
	}
	base := llvm_value(l, expression.array)
	if llvm_is_vla_type(types, element) {
		// The size of an element is a value, so the step is one too.
		offset := llvm.LLVMBuildMul(l.builder, index_64, llvm_type_size(l, element), "")
		indices := [1]llvm.LLVMValueRef{offset}
		return llvm.LLVMBuildGEP2(l.builder, llvm_int_type(l, 1), base, raw_data(indices[:]), 1, "")
	}
	indices := [1]llvm.LLVMValueRef{index_64}
	return llvm.LLVMBuildGEP2(l.builder, llvm_type(l, element), base, raw_data(indices[:]), 1, "")
}

// llvm_is_vla_type reports whether a type is an array whose length is only known
// while the program runs, or an array of one: the size of either is a value, not a
// number.
llvm_is_vla_type :: proc(types: ^Types, type_id: TypeId) -> bool {
	data, is_array := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(ArrayType)
	if !is_array {
		return false
	}
	return data.kind == .Variable || llvm_is_vla_type(types, data.element)
}

// llvm_type_size is the byte size of a type as a value: a number when the type is
// one the compiler knows the size of, and the product of the bounds the
// declaration gave when it is a variable length array (6.5.3.4).
llvm_type_size :: proc(l: ^Llvm, type_id: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	value := types_unqualified(types, type_strip_atomic(types, type_id))
	integer_type := llvm_type(l, TYPE_LLONG)
	if !llvm_is_vla_type(types, value) {
		return llvm.LLVMConstInt(integer_type, type_size(types, value), 0)
	}
	array := types_get(types, value).data.(ArrayType)
	element := llvm_type_size(l, array.element)
	if array.kind != .Variable {
		return llvm.LLVMBuildMul(l.builder, element, llvm.LLVMConstInt(integer_type, array.count, 0), "")
	}
	count := llvm_convert(l, llvm_value(l, array.bound), l.c.ast.nodes[array.bound].type, TYPE_LLONG)
	return llvm.LLVMBuildMul(l.builder, count, element, "")
}

// llvm_member_address is the address of a member: the address of the object plus
// the offset the layout gives the member, in bytes. The offset comes from the
// compiler's own layout, so a member is found the same way for every kind of
// object.
llvm_member_address :: proc(l: ^Llvm, node: NodeId, expression: MemberExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	object_type := l.c.ast.nodes[expression.object].type
	base: llvm.LLVMValueRef
	if expression.is_arrow {
		base = llvm_value(l, expression.object)
		object_type = llvm_element_type(types, object_type)
	} else {
		base = llvm_address(l, expression.object)
	}
	record, offset, ok := llvm_member_offset(l, object_type, expression.name)
	if !ok {
		codegen_error(l.c, node, "there is no member named '%s'", expression.name)
		return nil
	}
	_ = record
	return llvm_byte_offset(l, base, i64(offset))
}

// llvm_byte_offset steps a pointer by a number of bytes, which is what a member
// access and a bit-field both need.
llvm_byte_offset :: proc(l: ^Llvm, base: llvm.LLVMValueRef, offset: i64) -> llvm.LLVMValueRef {
	byte := llvm_int_type(l, 1)
	pointer := llvm.LLVMBuildBitCast(l.builder, base, llvm.LLVMPointerTypeInContext(l.ctx, 0), "")
	if offset == 0 {
		return pointer
	}
	index := llvm.LLVMConstInt(llvm_type(l, TYPE_LLONG), u64(offset), 1)
	indices := [1]llvm.LLVMValueRef{index}
	return llvm.LLVMBuildGEP2(l.builder, byte, pointer, raw_data(indices[:]), 1, "")
}

// llvm_member_offset finds where a member sits in a record: the offset of the
// member, following the path through any anonymous struct or union member.
llvm_member_offset :: proc(l: ^Llvm, type_id: TypeId, name: string) -> (record: RecordType, offset: u64, ok: bool) {
	types := &l.c.pool.types
	found, is_record := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(RecordType)
	if !is_record {
		return {}, 0, false
	}
	path := make([dynamic]int, context.temp_allocator)
	if !record_field_path(types, found, pool_intern_string(l.c.pool, name), &path) {
		return {}, 0, false
	}
	return found, record_field_offset(types, found, path[:]), true
}

// llvm_member_field is the innermost field a member expression names, and where
// it sits: what a bit-field needs, since its bits are in the field's own record.
llvm_member_field :: proc(l: ^Llvm, node: NodeId, expression: MemberExpr) -> (field: RecordField, offset: u64, ok: bool) {
	types := &l.c.pool.types
	object_type := l.c.ast.nodes[expression.object].type
	if expression.is_arrow {
		object_type = llvm_element_type(types, object_type)
	}
	record, is_record := types_get(types, types_unqualified(types, type_strip_atomic(types, object_type))).data.(RecordType)
	if !is_record {
		return {}, 0, false
	}
	path := make([dynamic]int, context.temp_allocator)
	if !record_field_path(types, record, pool_intern_string(l.c.pool, expression.name), &path) {
		return {}, 0, false
	}
	// Walk the path to the record the last field belongs to.
	inner := record
	for index in path[:len(path) - 1] {
		field_type := types_fields(types, inner)[index].type
		nested, is_nested := types_get(types, field_type).data.(RecordType)
		if !is_nested {
			return {}, 0, false
		}
		inner = nested
	}
	fields := types_fields(types, inner)
	return fields[path[len(path) - 1]], record_field_offset(types, record, path[:]), true
}

// llvm_is_bit_field reports whether an expression names a bit-field.
llvm_is_bit_field :: proc(l: ^Llvm, node: NodeId) -> bool {
	member, is_member := l.c.ast.nodes[node].data.(MemberExpr)
	if !is_member {
		return false
	}
	field, _, ok := llvm_member_field(l, node, member)
	return ok && field.bit_width >= 0
}

// BitFieldPlace is where a bit-field lives: the storage unit at the address, the
// bit the field starts at, and how many bits it has.
BitFieldPlace :: struct {
	unit_size:  u64,
	bit_offset: u64,
	width:      u64,
	signed:     bool,
}

// llvm_bit_field_place works out where a bit-field lives.
llvm_bit_field_place :: proc(l: ^Llvm, node: NodeId) -> (place: BitFieldPlace, ok: bool) {
	types := &l.c.pool.types
	member := l.c.ast.nodes[node].data.(MemberExpr)
	field, _, found := llvm_member_field(l, node, member)
	if !found || field.bit_width < 0 {
		return {}, false
	}
	object_type := l.c.ast.nodes[member.object].type
	if member.is_arrow {
		object_type = llvm_element_type(types, object_type)
	}
	record := types_get(types, types_unqualified(types, type_strip_atomic(types, object_type))).data.(RecordType)
	unit := bit_field_layout(types, record, llvm_member_index(l, object_type, member.name))
	return BitFieldPlace {
		// The bytes read are the run's, not the whole storage unit's: a member of
		// the struct can sit in the unit's unused bytes, and the run is the part
		// the field's bits are in.
		unit_size = unit.span_start + unit.span_size,
		bit_offset = unit.bit_offset,
		width = unit.width,
		signed = llvm_signed(types, field.type),
	}, true
}

// llvm_member_index is the index of a member among the fields of a record.
llvm_member_index :: proc(l: ^Llvm, type_id: TypeId, name: string) -> int {
	types := &l.c.pool.types
	record := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(RecordType)
	path := make([dynamic]int, context.temp_allocator)
	if !record_field_path(types, record, pool_intern_string(l.c.pool, name), &path) {
		return 0
	}
	return path[len(path) - 1]
}

// llvm_load_bit_field reads the value of a bit-field.
llvm_load_bit_field :: proc(l: ^Llvm, node: NodeId) -> llvm.LLVMValueRef {
	member := l.c.ast.nodes[node].data.(MemberExpr)
	return llvm_load_bit_field_at(l, node, llvm_member_address(l, node, member))
}

// llvm_load_bit_field_at reads a bit-field out of the storage unit at address:
// shift the field down to the bottom of the unit, keep its bits, and sign extend
// it when the field is signed.
llvm_load_bit_field_at :: proc(l: ^Llvm, node: NodeId, address: llvm.LLVMValueRef) -> llvm.LLVMValueRef {
	place, ok := llvm_bit_field_place(l, node)
	if !ok || address == nil {
		return nil
	}
	unit_type := llvm_int_type(l, place.unit_size)
	unit_bits := place.unit_size * 8
	unit := llvm.LLVMBuildLoad2(l.builder, unit_type, address, "")
	shifted := llvm.LLVMBuildLShr(l.builder, unit, llvm.LLVMConstInt(unit_type, place.bit_offset, 0), "")
	if place.width < unit_bits {
		shift := unit_bits - place.width
		wide := llvm.LLVMBuildShl(l.builder, shifted, llvm.LLVMConstInt(unit_type, shift, 0), "")
		if place.signed {
			shifted = llvm.LLVMBuildAShr(l.builder, wide, llvm.LLVMConstInt(unit_type, shift, 0), "")
		} else {
			shifted = llvm.LLVMBuildLShr(l.builder, wide, llvm.LLVMConstInt(unit_type, shift, 0), "")
		}
	}
	// The value came out of the run's own width, which can be narrower than the
	// field's type, so it is extended by the field's signedness.
	to := llvm_type(l, l.c.ast.nodes[node].type)
	if llvm.LLVMTypeOf(shifted) == to {
		return shifted
	}
	if place.signed {
		return llvm.LLVMBuildSExt(l.builder, shifted, to, "")
	}
	return llvm.LLVMBuildZExt(l.builder, shifted, to, "")
}

// llvm_store_bit_field writes the value of a bit-field.
llvm_store_bit_field :: proc(l: ^Llvm, node: NodeId, value: llvm.LLVMValueRef) {
	member := l.c.ast.nodes[node].data.(MemberExpr)
	llvm_store_bit_field_at(l, node, llvm_member_address(l, node, member), value)
}

// llvm_store_bit_field_at puts the low bits of value into the bits of the
// storage unit at address that the field owns, and leaves the rest of the unit
// alone.
llvm_store_bit_field_at :: proc(l: ^Llvm, node: NodeId, address: llvm.LLVMValueRef, value: llvm.LLVMValueRef) {
	place, ok := llvm_bit_field_place(l, node)
	if !ok || address == nil {
		return
	}
	llvm_store_bits_at(l, address, place, field_type_of(l, node), l.c.ast.nodes[node].type, value)
}

// llvm_store_bits_at puts the low bits of value into the bits of the storage unit
// at address that a bit-field owns, and leaves the rest of the unit alone. It takes
// the place itself, so an object being initialized, which has no member expression
// to name the field, writes it the same way an assignment does.
llvm_store_bits_at :: proc(l: ^Llvm, address: llvm.LLVMValueRef, place: BitFieldPlace, field_type: TypeId, from_type: TypeId, value: llvm.LLVMValueRef) {
	if address == nil {
		return
	}
	unit_type := llvm_int_type(l, place.unit_size)
	unit_bits := place.unit_size * 8
	old := llvm.LLVMBuildLoad2(l.builder, unit_type, address, "")
	mask_bits := place.width >= unit_bits ? max(u64) : (u64(1) << place.width) - 1
	mask := mask_bits << place.bit_offset
	kept := llvm.LLVMBuildAnd(l.builder, old, llvm.LLVMConstInt(unit_type, ~mask, 0), "")
	// The value is narrowed to the field's own type first, so that a value too wide
	// for the field keeps the bits C says it keeps, and then put in place in the
	// storage unit.
	narrowed := llvm_convert(l, value, from_type, field_type)
	wide := llvm_convert(l, narrowed, field_type, TYPE_ULLONG)
	bits := llvm_convert(l, llvm.LLVMBuildAnd(l.builder, wide, llvm.LLVMConstInt(llvm_type(l, TYPE_ULLONG), mask_bits, 0), ""), TYPE_ULLONG, field_type)
	moved := llvm_convert(l, llvm.LLVMBuildShl(l.builder, llvm_convert(l, bits, field_type, TYPE_ULLONG), llvm.LLVMConstInt(llvm_type(l, TYPE_ULLONG), place.bit_offset, 0), ""), TYPE_ULLONG, field_type)
	unit := llvm_convert_bits(l, moved, llvm.LLVMTypeOf(moved), unit_type)
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildOr(l.builder, kept, unit, ""), address)
}

// llvm_convert_bits moves an integer from one LLVM integer type to another, which
// is what a bit-field's value needs when the storage unit is wider or narrower
// than the field's own type.
llvm_convert_bits :: proc(l: ^Llvm, value: llvm.LLVMValueRef, from, to: llvm.LLVMTypeRef) -> llvm.LLVMValueRef {
	if from == to {
		return value
	}
	if llvm.LLVMGetIntTypeWidth(from) > llvm.LLVMGetIntTypeWidth(to) {
		return llvm.LLVMBuildTrunc(l.builder, value, to, "")
	}
	return llvm.LLVMBuildZExt(l.builder, value, to, "")
}

// field_type_of is the declared type of the field a member expression names.
field_type_of :: proc(l: ^Llvm, node: NodeId) -> TypeId {
	member := l.c.ast.nodes[node].data.(MemberExpr)
	field, _, ok := llvm_member_field(l, node, member)
	if !ok {
		return l.c.ast.nodes[node].type
	}
	return field.type
}
