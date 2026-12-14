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

// llvm_image_list writes a braced initializer into the image, following the
// designators when it has any and filling the members in order when it does not.
llvm_image_list :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, init: InitList) {
	if !llvm_init_has_designators(l, init) {
		cursor := 0
		llvm_image_aggregate(l, image, type_id, offset, init, &cursor)
		return
	}
	types := &l.c.pool.types
	index: u64 = 0
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case ArrayType:
		element_size := type_size(types, data.element)
		for item in ast_list(l.c.ast, init.items) {
			item_data := l.c.ast.nodes[item].data.(InitItem)
			if len(ast_list(l.c.ast, item_data.designators)) > 0 {
				element, at := llvm_init_designators(l, item_data.designators, type_id, 0)
				llvm_image_item(l, image, element, offset + at, item_data.value)
				// The items after a designator carry on from the element it named
				// (6.7.8p17).
				index = llvm_init_designated_index(l, item_data.designators) + 1
				continue
			}
			llvm_image_item(l, image, data.element, offset + index * element_size, item_data.value)
			index += 1
		}
	case RecordType:
		fields := types_fields(types, data)
		for item in ast_list(l.c.ast, init.items) {
			item_data := l.c.ast.nodes[item].data.(InitItem)
			if len(ast_list(l.c.ast, item_data.designators)) > 0 {
				member, at := llvm_init_designators(l, item_data.designators, type_id, 0)
				llvm_image_item(l, image, member, offset + at, item_data.value)
				index = u64(llvm_init_designated_field(l, item_data.designators, fields) + 1)
				continue
			}
			if index >= u64(len(fields)) {
				return
			}
			at := field_offset(types, data, int(index))
			llvm_image_item(l, image, fields[index].type, offset + at, item_data.value)
			index += 1
		}
	case:
		items := ast_list(l.c.ast, init.items)
		if len(items) > 0 {
			llvm_image_item(l, image, type_id, offset, l.c.ast.nodes[items[0]].data.(InitItem).value)
		}
	}
}

// llvm_image_aggregate fills an aggregate from a list, taking as many items as it
// needs and leaving the cursor after the last one, so that braces left out of a
// nested aggregate are filled in order.
llvm_image_aggregate :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, init: InitList, cursor: ^int) {
	types := &l.c.pool.types
	items := ast_list(l.c.ast, init.items)
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case ArrayType:
		count := data.count
		if data.kind != .Fixed {
			count = u64(len(items))
		}
		element_size := type_size(types, data.element)
		for index in u64(0) ..< count {
			if cursor^ >= len(items) {
				return
			}
			llvm_image_element(l, image, data.element, offset + index * element_size, init, cursor)
		}
	case RecordType:
		for field, index in types_fields(types, data) {
			if cursor^ >= len(items) {
				return
			}
			at := offset + field_offset(types, data, index)
			llvm_image_element(l, image, field.type, at, init, cursor)
		}
	case:
		if cursor^ < len(items) {
			llvm_image_item(l, image, type_id, offset, l.c.ast.nodes[items[cursor^]].data.(InitItem).value)
			cursor^ += 1
		}
	}
}

// llvm_image_element fills one member or element from the next item of the list.
llvm_image_element :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, init: InitList, cursor: ^int) {
	items := ast_list(l.c.ast, init.items)
	value := l.c.ast.nodes[items[cursor^]].data.(InitItem).value
	if list, is_list := l.c.ast.nodes[value].data.(InitList); is_list {
		cursor^ += 1
		llvm_image_list(l, image, type_id, offset, list)
		return
	}
	// A string literal fills an array of char whole, even with the braces left off
	// (6.7.8p14, p20).
	if _, is_string := l.c.ast.nodes[value].data.(StringLiteral); is_string && llvm_is_char_array(l, type_id) {
		cursor^ += 1
		llvm_image_item(l, image, type_id, offset, value)
		return
	}
	// Braces left out of a nested aggregate: it takes the items it needs from
	// where the cursor is (6.7.8p20).
	if llvm_is_aggregate_type(l, type_id) {
		llvm_image_aggregate(l, image, type_id, offset, init, cursor)
		return
	}
	cursor^ += 1
	llvm_image_item(l, image, type_id, offset, value)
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
