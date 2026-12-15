package main

// Size and alignment of the types of types.odin, for the target the compiler
// builds for: x86-64 Linux (LP64). Sizes are in bytes, alignments too, and both
// are powers of two.
//
// The sizes are those of the C types on that target: char 1, short 2, int 4,
// long 8, long long 8, float 4, double 8, long double 16, a pointer 8, _Bool 1
// and an enum the size of its underlying type. A struct takes the space its
// members need with the padding the alignment rules ask for (6.7.2.1), and a
// union the space of its largest member.
//
// Bit-fields are packed into storage units of the declared type the way the
// System V ABI does it: a field starts in the current unit when it still fits
// there, and otherwise begins a new one.

Layout :: struct {
	size:  u64,
	align: u64,
}

// type_layout is the size and alignment of a type. A type whose size is not
// known yet (an incomplete struct, an array of unknown length) has size 0.
type_layout :: proc(types: ^Types, id: TypeId) -> Layout {
	if id == TYPE_NONE {
		return Layout{size = 0, align = 1}
	}
	t := types_get(types, id)
	#partial switch data in t.data {
	case VoidType:
		return Layout{size = 0, align = 1}
	case BoolType:
		return Layout{size = 1, align = 1}
	case IntType:
		return int_type_layout(data)
	case FloatType:
		return float_type_layout(data)
	case ComplexType:
		inner := float_type_layout(FloatType{kind = data.kind})
		return Layout{size = inner.size * 2, align = inner.align}
	case PointerType:
		return Layout{size = 8, align = 8}
	case AtomicOf:
		return type_layout(types, data.inner)
	case ArrayType:
		element := type_layout(types, data.element)
		if data.kind != .Fixed {
			return Layout{size = 0, align = element.align}
		}
		return Layout{size = element.size * data.count, align = element.align}
	case RecordType:
		return record_layout(types, data)
	case EnumeratedType:
		return type_layout(types, types_enum(types, data).underlying)
	case FunctionType:
		return Layout{size = 0, align = 1}
	}
	return Layout{size = 0, align = 1}
}

type_size :: proc(types: ^Types, id: TypeId) -> u64 {
	return type_layout(types, id).size
}

type_align :: proc(types: ^Types, id: TypeId) -> u64 {
	return type_layout(types, id).align
}

int_type_layout :: proc(int: IntType) -> Layout {
	switch int.kind {
	case .Char:
		return Layout{size = 1, align = 1}
	case .Short:
		return Layout{size = 2, align = 2}
	case .Int:
		return Layout{size = 4, align = 4}
	case .Long, .LongLong:
		return Layout{size = 8, align = 8}
	}
	return Layout{size = 4, align = 4}
}

float_type_layout :: proc(float: FloatType) -> Layout {
	switch float.kind {
	case .Float:
		return Layout{size = 4, align = 4}
	case .Double:
		return Layout{size = 8, align = 8}
	case .LongDouble:
		return Layout{size = 16, align = 16}
	}
	return Layout{size = 8, align = 8}
}

// member_alignment is how strictly a member is aligned: the alignment its type
// needs, or the stricter one its _Alignas asked for (6.7.5).
member_alignment :: proc(types: ^Types, field: RecordField) -> u64 {
	return max(type_layout(types, field.type).align, field.alignment)
}

// record_layout lays out the members of a struct or union.
record_layout :: proc(types: ^Types, record: RecordType) -> Layout {
	r := types_record(types, record)
	if !r.is_complete {
		return Layout{size = 0, align = 1}
	}
	fields := types_fields(types, record)
	if r.kind == .Union {
		return union_layout(types, fields)
	}
	return struct_layout(types, fields)
}

struct_layout :: proc(types: ^Types, fields: []RecordField) -> Layout {
	offset: u64 = 0
	align: u64 = 1
	// The storage unit of a run of bit-fields, and how much of it is used.
	unit_offset: u64 = 0
	unit_size: u64 = 0
	unit_used: u64 = 0
	for field in fields {
		member := type_layout(types, field.type)
		member_align := member_alignment(types, field)
		// An unnamed bit-field takes room for its bits but does not raise the
		// alignment of the object, which is what the ABI does (6.7.2.1).
		if field.bit_width < 0 || field.name != NULL_STRING {
			align = max(align, member_align)
		}
		if field.bit_width == 0 {
			// A zero width bit-field is unnamed and ends the unit it is in: no further
			// bit-field is packed into that unit, and the next one starts at the next
			// boundary (6.7.2.1p11).
			if unit_size != 0 {
				offset = unit_offset + unit_size
			}
			unit_size = 0
			offset = align_up(offset, member_align)
			continue
		}
		if field.bit_width >= 0 {
			width := u64(field.bit_width)
			if unit_size == 0 {
				// A run of bit-fields starts in the storage unit that already holds the
				// bytes used, when the bits still fit in it, which is what the ABI does
				// (6.7.2.1).
				start := offset - offset % member.size
				if used := (offset - start) * 8; used + width <= member.size * 8 {
					unit_offset = start
					unit_size = member.size
					unit_used = used
					offset = start + member.size
					unit_used += width
					continue
				}
			}
			if unit_size == 0 || unit_used + width > unit_size * 8 {
				offset = align_up(offset, member_align)
				unit_offset = offset
				unit_size = member.size
				unit_used = 0
				offset += member.size
			}
			unit_used += width
			continue
		}
		// A member after a run of bit-fields starts at the byte that follows the last
		// bit used, not after the whole storage unit (6.7.2.1).
		if unit_size != 0 {
			offset = unit_offset + (unit_used + 7) / 8
		}
		unit_size = 0
		offset = align_up(offset, member_align)
		offset += member.size
	}
	// An object that ends in bit-fields is as long as the bits it uses, rounded up to
	// its alignment, not as long as the storage unit they sit in (6.7.2.1).
	if unit_size != 0 {
		offset = unit_offset + (unit_used + 7) / 8
	}
	return Layout{size = align_up(offset, align), align = align}
}

union_layout :: proc(types: ^Types, fields: []RecordField) -> Layout {
	size: u64 = 0
	align: u64 = 1
	for field in fields {
		member := type_layout(types, field.type)
		align = max(align, member_alignment(types, field))
		size = max(size, member.size)
	}
	return Layout{size = align_up(size, align), align = align}
}

// BitField is where a bit-field sits: the byte offset of the storage unit it is
// kept in, and the bit it starts at inside that unit.
BitField :: struct {
	byte_offset: u64,
	bit_offset:  u64,
	width:       u64,
	// The bytes the field's run of bit-fields uses, from the byte the run starts
	// in: span_start bytes into the storage unit, span_size bytes long. A run is
	// narrower than its storage unit whenever the fields in it do not use every
	// bit, and another member may then sit in the unit's remaining bytes.
	span_start: u64,
	span_size:  u64,
}

// bit_field_mask is the bits a field of this width covers.
bit_field_mask :: proc(width: u64) -> u64 {
	if width >= 64 {
		return ~u64(0)
	}
	return (u64(1) << width) - 1
}

// bit_field_layout finds the storage unit of a bit-field member, the bit it
// starts at, and the bytes of the run of bit-fields it belongs to. Fields that
// share a unit share its bytes and are told apart by the bit offset, which is
// what reading or writing one of them needs.
bit_field_layout :: proc(types: ^Types, record: RecordType, index: int) -> BitField {
	return bit_field_run(types, record, index, bit_field_raw(types, record, index))
}

// bit_field_run is the bytes a run of bit-fields uses: from the first byte any
// field of the run touches to the last. The run starts at the unit and ends at
// the byte after its highest used bit, so it is the unit's size only when the
// fields fill it.
bit_field_run :: proc(types: ^Types, record: RecordType, index: int, field_bits: BitField) -> BitField {
	bits := field_bits
	fields := types_fields(types, record)
	if index < 0 || index >= len(fields) {
		return bits
	}
	if types_record(types, record).kind == .Union {
		// Every member of a union starts at its first byte (6.7.2.1), so the run
		// covers the member's own type.
		bits.span_start = 0
		bits.span_size = type_size(types, fields[index].type)
		return bits
	}
	start := bits.bit_offset / 8
	end := start + (bits.bit_offset % 8 + bits.width + 7) / 8
	for field, i in fields {
		if i == index || field.bit_width < 0 {
			continue
		}
		other := bit_field_raw(types, record, i)
		if other.byte_offset != bits.byte_offset {
			continue
		}
		other_start := other.bit_offset / 8
		other_end := other_start + (other.bit_offset % 8 + other.width + 7) / 8
		start = min(start, other_start)
		end = max(end, other_end)
	}
	bits.span_start = start
	bits.span_size = end - start
	return bits
}

// bit_field_raw finds the storage unit of a bit-field member and the bit it
// starts at, without the run's bytes.
bit_field_raw :: proc(types: ^Types, record: RecordType, index: int) -> BitField {
	fields := types_fields(types, record)
	// Every bit-field of a union starts at bit 0 of the union (6.7.2.1).
	if types_record(types, record).kind == .Union {
		if index < len(fields) {
			return BitField{width = u64(max(fields[index].bit_width, 0))}
		}
		return {}
	}
	offset: u64 = 0
	unit_offset: u64 = 0
	unit_size: u64 = 0
	unit_used: u64 = 0
	for field, i in fields {
		member := type_layout(types, field.type)
		member_align := member_alignment(types, field)
		if field.bit_width == 0 {
			// A zero width bit-field is unnamed and ends the unit it is in: no further
			// bit-field is packed into that unit, and the next one starts at the next
			// boundary (6.7.2.1p11).
			if unit_size != 0 {
				offset = unit_offset + unit_size
			}
			unit_size = 0
			offset = align_up(offset, member_align)
			continue
		}
		if field.bit_width >= 0 {
			width := u64(field.bit_width)
			if unit_size == 0 {
				start := offset - offset % member.size
				if used := (offset - start) * 8; used + width <= member.size * 8 {
					unit_offset = start
					unit_size = member.size
					unit_used = used
					offset = start + member.size
					if i == index {
						return BitField{byte_offset = unit_offset, bit_offset = unit_used, width = width}
					}
					unit_used += width
					continue
				}
			}
			if unit_size == 0 || unit_used + width > unit_size * 8 {
				offset = align_up(offset, member_align)
				unit_offset = offset
				unit_size = member.size
				unit_used = 0
				offset += member.size
			}
			if i == index {
				return BitField{byte_offset = unit_offset, bit_offset = unit_used, width = width}
			}
			unit_used += width
			continue
		}
		if unit_size != 0 {
			offset = unit_offset + (unit_used + 7) / 8
		}
		unit_size = 0
		offset = align_up(offset, member_align)
		offset += member.size
	}
	return {}
}

// field_offset is where a member of a struct starts, in bytes.
field_offset :: proc(types: ^Types, record: RecordType, index: int) -> u64 {
	fields := types_fields(types, record)
	if types_record(types, record).kind == .Union {
		return 0
	}
	offset: u64 = 0
	unit_offset: u64 = 0
	unit_size: u64 = 0
	unit_used: u64 = 0
	for field, i in fields {
		member := type_layout(types, field.type)
		member_align := member_alignment(types, field)
		if field.bit_width == 0 {
			// A zero width bit-field is unnamed and ends the unit it is in: no further
			// bit-field is packed into that unit, and the next one starts at the next
			// boundary (6.7.2.1p11).
			if unit_size != 0 {
				offset = unit_offset + unit_size
			}
			unit_size = 0
			offset = align_up(offset, member_align)
			continue
		}
		if field.bit_width >= 0 {
			width := u64(field.bit_width)
			if unit_size == 0 {
				start := offset - offset % member.size
				if used := (offset - start) * 8; used + width <= member.size * 8 {
					unit_offset = start
					unit_size = member.size
					unit_used = used
					offset = start + member.size
					if i == index {
						return unit_offset
					}
					unit_used += width
					continue
				}
			}
			if unit_size == 0 || unit_used + width > unit_size * 8 {
				offset = align_up(offset, member_align)
				if i == index {
					return offset
				}
				unit_offset = offset
				unit_size = member.size
				unit_used = 0
				offset += member.size
			} else if i == index {
				return unit_offset
			}
			unit_used += width
			continue
		}
		if unit_size != 0 {
			offset = unit_offset + (unit_used + 7) / 8
		}
		unit_size = 0
		offset = align_up(offset, member_align)
		if i == index {
			return offset
		}
		offset += member.size
	}
	return 0
}

align_up :: proc(value, alignment: u64) -> u64 {
	if alignment <= 1 {
		return value
	}
	return (value + alignment - 1) / alignment * alignment
}

// record_field_path finds a member by name, descending into the members that have
// no name of their own, whose members are members of the record that holds them
// (6.7.2.1). It fills path with the index walked through at each level, and says
// whether the name was found.
record_field_path :: proc(types: ^Types, record: RecordType, name: StringId, path: ^[dynamic]int) -> bool {
	for field, index in types_fields(types, record) {
		if field.name == name {
			append(path, index)
			return true
		}
		inner, is_record := types_get(types, type_strip_atomic(types, field.type)).data.(RecordType)
		if field.name != NULL_STRING || !is_record {
			continue
		}
		append(path, index)
		if record_field_path(types, inner, name, path) {
			return true
		}
		pop(path)
	}
	return false
}

// record_field_offset is the distance from the start of a record to the member a
// path names, with the offset of every member walked through added up.
record_field_offset :: proc(types: ^Types, record: RecordType, path: []int) -> u64 {
	offset: u64 = 0
	current := record
	for index in path {
		offset += field_offset(types, current, index)
		field := types_fields(types, current)[index]
		if inner, is_record := types_get(types, type_strip_atomic(types, field.type)).data.(RecordType); is_record {
			current = inner
		}
	}
	return offset
}

// record_member is the member a name reaches, descending into the members that
// have no name of their own.
record_member :: proc(types: ^Types, record: RecordType, name: StringId) -> (field: RecordField, ok: bool) {
	for member in types_fields(types, record) {
		if member.name == name {
			return member, true
		}
		inner, is_record := types_get(types, type_strip_atomic(types, member.type)).data.(RecordType)
		if member.name != NULL_STRING || !is_record {
			continue
		}
		if found, found_ok := record_member(types, inner, name); found_ok {
			return found, true
		}
	}
	return {}, false
}
