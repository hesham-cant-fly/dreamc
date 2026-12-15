package main

import "llvm"

// Structs and unions as LLVM types. The members are laid out where the
// compiler's own layout puts them, with the gaps between them written out as
// padding, so an object of the LLVM type has the size and the alignment of the
// C type. Member access does not use the LLVM member indices: it adds the byte
// offset the layout gives to the address of the object, so a member is read at
// the same place whether it is a plain field or a bit-field.

// llvm_record_type is the LLVM struct type of a C struct or union.
llvm_record_type :: proc(l: ^Llvm, data: RecordType) -> llvm.LLVMTypeRef {
	types := &l.c.pool.types
	record := types_record(types, data)
	layout := record_layout(types, data)
	if !record.is_complete || layout.size == 0 {
		// An incomplete type has no members to describe; nothing may be loaded or
		// stored through it, so an empty struct is enough.
		return llvm.LLVMStructTypeInContext(l.ctx, nil, 0, 0)
	}
	members := make([dynamic]llvm.LLVMTypeRef, context.temp_allocator)
	if record.kind == .Union {
		llvm_union_members(l, layout, &members)
	} else {
		llvm_struct_members(l, data, layout, &members)
	}
	return llvm.LLVMStructTypeInContext(l.ctx, raw_data(members), u32(len(members)), 0)
}

// llvm_union_members describes a union as one member of the union's alignment,
// which is what makes the LLVM type have that alignment, and padding up to the
// union's size.
llvm_union_members :: proc(l: ^Llvm, layout: Layout, members: ^[dynamic]llvm.LLVMTypeRef) {
	anchor := llvm_alignment_member(l, layout.align)
	append(members, anchor)
	if layout.size > layout.align {
		append(members, llvm.LLVMArrayType2(llvm_int_type(l, 1), layout.size - layout.align))
	}
}

// llvm_alignment_member is a type of the given size and alignment: an integer
// for the sizes up to 8, and a long double for 16, which is the one C type of
// that alignment.
llvm_alignment_member :: proc(l: ^Llvm, align: u64) -> llvm.LLVMTypeRef {
	if align >= 16 {
		return llvm.LLVMX86FP80TypeInContext(l.ctx)
	}
	return llvm_int_type(l, max(align, 1))
}

// llvm_struct_members walks the fields of a struct in order, adding padding up
// to each member's offset and the member itself. A run of bit-fields that share
// a storage unit is one member of the bytes the run uses, which is narrower than
// the unit when the fields do not fill it: an LLVM member cannot overlap
// another, and the next member of the struct starts in the unit's remaining
// bytes. The member is an array of bytes and not an integer, because an integer
// of three bytes would be aligned to four and push the members after it along.
llvm_struct_members :: proc(l: ^Llvm, record_type: RecordType, layout: Layout, members: ^[dynamic]llvm.LLVMTypeRef) {
	types := &l.c.pool.types
	fields := types_fields(types, record_type)
	cursor: u64 = 0
	for field, index in fields {
		if field.bit_width >= 0 {
			unit := bit_field_layout(types, record_type, index)
			start := unit.byte_offset + unit.span_start
			if start < cursor || unit.span_size == 0 {
				// Another field of the same run already described its bytes.
				continue
			}
			cursor = llvm_add_padding(l, cursor, start, members)
			append(members, llvm.LLVMArrayType2(llvm_int_type(l, 1), unit.span_size))
			cursor += unit.span_size
			continue
		}
		offset := field_offset(types, record_type, index)
		cursor = llvm_add_padding(l, cursor, offset, members)
		append(members, llvm_type(l, field.type))
		cursor += type_size(types, field.type)
	}
	llvm_add_padding(l, cursor, layout.size, members)
}

// llvm_add_padding adds a member of the bytes between where the previous member
// ended and where the next one starts, and returns the position after it.
llvm_add_padding :: proc(l: ^Llvm, cursor, offset: u64, members: ^[dynamic]llvm.LLVMTypeRef) -> u64 {
	if offset <= cursor {
		return cursor
	}
	append(members, llvm.LLVMArrayType2(llvm_int_type(l, 1), offset - cursor))
	return offset
}
