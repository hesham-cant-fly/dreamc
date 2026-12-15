package main

import "llvm"

// The initial value of an object with static storage duration: the bytes it
// starts with, and the places in them where an address goes.
//
// An address cannot be a byte, so the image keeps those places apart: the bytes
// fill the object, and each address is recorded with the offset it belongs at.
// The LLVM constant of the object is then built from the two, member by member
// over the type's layout, so that a struct's padding and a bit-field's storage
// unit are written the way the object will hold them (6.7.8, 6.6).

// Image is the starting value of an object: its bytes, and the addresses that go
// into it at a given offset.
Image :: struct {
	bytes:  []u8,
	fixups: map[u64]llvm.LLVMValueRef,
}

// llvm_image_make is an image of an object of the given size, all zero.
llvm_image_make :: proc(size: u64) -> Image {
	return Image{bytes = make([]u8, size), fixups = make(map[u64]llvm.LLVMValueRef)}
}

// llvm_image_destroy frees an image.
llvm_image_destroy :: proc(image: ^Image) {
	delete(image.bytes)
	delete(image.fixups)
}

// llvm_constant_initializer is the LLVM constant an object starts with. An
// object without an initializer starts as zero.
llvm_constant_initializer :: proc(l: ^Llvm, type_id: TypeId, init: NodeId) -> llvm.LLVMValueRef {
	made := llvm_type(l, type_id)
	if init == NULL_NODE {
		return llvm.LLVMConstNull(made)
	}
	image := llvm_image_make(type_size(&l.c.pool.types, type_id))
	defer llvm_image_destroy(&image)
	llvm_image_fill(l, &image, type_id, 0, init)
	return llvm_constant_from_image(l, type_id, 0, &image)
}

// llvm_image_fill writes the initial value of an object of type_id into the image
// at offset.
llvm_image_fill :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, init: NodeId) {
	if literal, is_literal := l.c.ast.nodes[init].data.(StringLiteral); is_literal && llvm_is_char_array(l, type_id) {
		llvm_image_string(l, image, type_id, offset, literal)
		return
	}
	if list, is_list := l.c.ast.nodes[init].data.(InitList); is_list {
		if literal, is_string := llvm_braced_string(l, list); is_string && llvm_is_char_array(l, type_id) {
			llvm_image_string(l, image, type_id, offset, literal)
			return
		}
		llvm_image_list(l, image, type_id, offset, list)
		return
	}
	llvm_image_item(l, image, type_id, offset, init)
}

// llvm_image_list writes a braced initializer into the image: each item goes to the
// place the walk has reached, which follows the designators and the members in order
// (6.7.8).
llvm_image_list :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, init: InitList) {
	w := InitWalk{ast = l.c.ast, pool = l.c.pool, sema = l.c.sema}
	if literal, is_string := llvm_braced_string(l, init); is_string && init_is_char_array(w, type_id) {
		llvm_image_string(l, image, type_id, offset, literal)
		return
	}
	cursor := init_cursor_start(w, type_id)
	for item in ast_list(l.c.ast, init.items) {
		item_data := l.c.ast.nodes[item].data.(InitItem)
		if len(ast_list(l.c.ast, item_data.designators)) > 0 {
			if !init_cursor_designate(w, type_id, item_data.designators, &cursor) {
				continue
			}
		}
		if cursor.done {
			return
		}
		place, at := init_cursor_place(w, type_id, cursor)
		// Braces left out of a nested aggregate: the value fills its first leaf, and
		// the items after it fill the rest (6.7.8p20).
		if !init_item_whole(w, item_data.value, place) {
			init_cursor_descend(w, type_id, &cursor)
			place, at = init_cursor_place(w, type_id, cursor)
		}
		if bits, field_type, is_bit_field := init_cursor_bit_field(w, type_id, cursor); is_bit_field {
			llvm_image_bit_field(l, image, field_type, offset + at, bits, item_data.value)
		} else {
			llvm_image_item(l, image, place, offset + at, item_data.value)
		}
		init_cursor_advance(w, type_id, &cursor)
	}
}

// llvm_image_bit_field writes one bit-field of an object the compiler fills in:
// the storage unit's bytes are read, the field's bits are replaced, and the unit
// is written back, so the fields that share it keep their own bits (6.7.2.1).
llvm_image_bit_field :: proc(l: ^Llvm, image: ^Image, field_type: TypeId, offset: u64, bits: BitField, value: NodeId) {
	unit_size := type_size(&l.c.pool.types, field_type)
	raw, ok := sema_constant(l.c.sema, value)
	if !ok {
		codegen_error(l.c, value, "this is not a constant the program can start with")
		return
	}
	mask := bit_field_mask(bits.width) << bits.bit_offset
	unit := llvm_image_read(image, offset, unit_size)
	llvm_image_integer(image, unit_size, offset, (unit & ~mask) | ((u64(raw) << bits.bit_offset) & mask))
}

// llvm_image_item writes one value at its place in the object: a list fills an
// aggregate, and anything else is a value the type converts to.
llvm_image_item :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, value: NodeId) {
	if list, is_list := l.c.ast.nodes[value].data.(InitList); is_list {
		llvm_image_list(l, image, type_id, offset, list)
		return
	}
	if literal, is_literal := l.c.ast.nodes[value].data.(StringLiteral); is_literal && llvm_is_char_array(l, type_id) {
		llvm_image_string(l, image, type_id, offset, literal)
		return
	}
	llvm_image_value(l, image, type_id, offset, value)
}

// llvm_image_string writes the characters of a string literal and the zero after
// them into an array of char.
llvm_image_string :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, literal: StringLiteral) {
	types := &l.c.pool.types
	array := types_get(types, types_unqualified(types, type_id)).data.(ArrayType)
	element_size := type_size(types, array.element)
	count := array.kind == .Fixed ? array.count : u64(len(literal.value) + 1)
	for index in u64(0) ..< count {
		at := offset + index * element_size
		if at >= u64(len(image.bytes)) {
			return
		}
		image.bytes[at] = index < u64(len(literal.value)) ? literal.value[index] : 0
	}
}
