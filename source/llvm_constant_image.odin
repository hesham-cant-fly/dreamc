package main

import "llvm"

// An image, turned into the LLVM constant of the object it describes. The walk
// follows the same member list the LLVM type was built from, so a padding member
// is a zero of its own type and a bit-field's storage unit is the integer its
// bytes spell.

// llvm_constant_from_image is the LLVM constant of an object of type_id whose
// bytes are in the image, starting at offset.
llvm_constant_from_image :: proc(l: ^Llvm, type_id: TypeId, offset: u64, image: ^Image) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	made := llvm_type(l, type_id)
	#partial switch data in types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data {
	case RecordType:
		return llvm_record_constant(l, data, offset, image)
	case ArrayType:
		return llvm_array_constant(l, data, offset, image)
	case ComplexType:
		return llvm_complex_constant(l, data, offset, image)
	case FloatType:
		return llvm_float_from_image(l, type_id, offset, image)
	}
	if llvm_is_pointer(types, type_id) {
		// An address is not made of bytes: where one belongs, the constant is the
		// address itself. It is looked for here, and not before the switch, because
		// an aggregate whose first member is a pointer has its member at the offset
		// the aggregate starts at.
		if fixup, ok := image.fixups[offset]; ok {
			return fixup
		}
		return llvm.LLVMConstPointerNull(made)
	}
	return llvm.LLVMConstInt(made, llvm_image_read(image, offset, type_size(types, type_id)), 0)
}

// llvm_record_constant builds the constant of a struct or a union, member by
// member, in the order the LLVM type was built in.
llvm_record_constant :: proc(l: ^Llvm, record_type: RecordType, offset: u64, image: ^Image) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	record := types_record(types, record_type)
	layout := record_layout(types, record_type)
	if !record.is_complete || layout.size == 0 {
		return llvm.LLVMStructTypeInContext(l.ctx, nil, 0, 0) == nil ? nil : llvm.LLVMConstNull(llvm_type(l, types_intern(types, record_type)))
	}
	values := make([dynamic]llvm.LLVMValueRef, context.temp_allocator)
	if record.kind == .Union {
		anchor := llvm_alignment_member(l, layout.align)
		append(&values, llvm.LLVMConstInt(anchor, llvm_image_read(image, offset, layout.align), 0))
		if layout.size > layout.align {
			append(&values, llvm.LLVMConstNull(llvm.LLVMArrayType2(llvm_int_type(l, 1), layout.size - layout.align)))
		}
		return llvm.LLVMConstStructInContext(l.ctx, raw_data(values), u32(len(values)), 0)
	}
	cursor: u64 = 0
	for field, index in types_fields(types, record_type) {
		if field.bit_width >= 0 {
			unit := bit_field_layout(types, record_type, index)
			start := unit.byte_offset + unit.span_start
			if start < cursor || unit.span_size == 0 {
				continue
			}
			llvm_constant_padding(l, cursor, start, &values)
			append(&values, llvm_byte_array_constant(l, offset + start, unit.span_size, image))
			cursor = start + unit.span_size
			continue
		}
		at := field_offset(types, record_type, index)
		llvm_constant_padding(l, cursor, at, &values)
		append(&values, llvm_constant_from_image(l, field.type, offset + at, image))
		cursor = at + type_size(types, field.type)
	}
	llvm_constant_padding(l, cursor, layout.size, &values)
	return llvm.LLVMConstStructInContext(l.ctx, raw_data(values), u32(len(values)), 0)
}

// llvm_byte_array_constant is the bytes at an offset as the array member a run of
// bit-fields is described by.
llvm_byte_array_constant :: proc(l: ^Llvm, offset, size: u64, image: ^Image) -> llvm.LLVMValueRef {
	byte := llvm_int_type(l, 1)
	bytes := make([]llvm.LLVMValueRef, size, context.temp_allocator)
	for index in u64(0) ..< size {
		bytes[index] = llvm.LLVMConstInt(byte, llvm_image_read(image, offset + index, 1), 0)
	}
	return llvm.LLVMConstArray2(byte, raw_data(bytes), size)
}

// llvm_constant_padding adds the zero of the padding member between two members.
llvm_constant_padding :: proc(l: ^Llvm, cursor, offset: u64, values: ^[dynamic]llvm.LLVMValueRef) {
	if offset <= cursor {
		return
	}
	append(values, llvm.LLVMConstNull(llvm.LLVMArrayType2(llvm_int_type(l, 1), offset - cursor)))
}

// llvm_array_constant builds the constant of an array, element by element.
llvm_array_constant :: proc(l: ^Llvm, data: ArrayType, offset: u64, image: ^Image) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	count := data.kind == .Fixed ? data.count : 0
	element_size := type_size(types, data.element)
	values := make([]llvm.LLVMValueRef, count, context.temp_allocator)
	for index in u64(0) ..< count {
		values[index] = llvm_constant_from_image(l, data.element, offset + index * element_size, image)
	}
	return llvm.LLVMConstArray2(llvm_type(l, data.element), raw_data(values), count)
}

// llvm_complex_constant builds the constant of a complex number: its two parts.
llvm_complex_constant :: proc(l: ^Llvm, data: ComplexType, offset: u64, image: ^Image) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	inner := types_intern(types, FloatType{kind = data.kind})
	size := type_size(types, inner)
	values := [2]llvm.LLVMValueRef {
		llvm_float_from_image(l, inner, offset, image),
		llvm_float_from_image(l, inner, offset + size, image),
	}
	return llvm.LLVMConstStructInContext(l.ctx, raw_data(values[:]), 2, 0)
}

// llvm_float_from_image is the floating point constant the image holds at
// offset, read as the bytes the machine reads it back from.
llvm_float_from_image :: proc(l: ^Llvm, type_id: TypeId, offset: u64, image: ^Image) -> llvm.LLVMValueRef {
	size := type_size(&l.c.pool.types, type_id)
	bits := llvm_image_read(image, offset, size)
	if size == 4 {
		return llvm.LLVMConstReal(llvm_type(l, type_id), f64(transmute(f32)u32(bits)))
	}
	return llvm.LLVMConstReal(llvm_type(l, type_id), transmute(f64)bits)
}
