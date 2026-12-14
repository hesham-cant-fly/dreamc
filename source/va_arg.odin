package main

// How the ABI hands an aggregate argument over (3.5.7), which both backends need
// when an aggregate is read out of a va_list: the eightbytes it takes are each one
// of the integer registers or one of the SSE ones, and a struct that needs one of
// each, or more than two, is in memory.

// VaArgClass is the class of an aggregate argument.
VaArgClass :: enum {
	Integer,
	Sse,
	Memory,
}

// va_arg_eightbytes is how many eightbytes an aggregate takes, and which of them
// hold floating point values. It is -1 when the aggregate is not passed in
// registers at all, which is what a size past two eightbytes means (3.5.7).
va_arg_eightbytes :: proc(types: ^Types, type_id: TypeId, floats: ^[2]bool) -> int {
	size := int(type_size(types, type_id))
	if size > X86_BY_VALUE_MAX {
		return -1
	}
	if !va_arg_marks(types, type_id, 0, floats) {
		return -1
	}
	return (max(size, 1) + 7) / 8
}

// va_arg_class is how an aggregate of this type is handed over.
va_arg_class :: proc(types: ^Types, type_id: TypeId) -> VaArgClass {
	floats: [2]bool
	eightbytes := va_arg_eightbytes(types, type_id, &floats)
	if eightbytes < 0 {
		return .Memory
	}
	floating := 0
	for i in 0 ..< eightbytes {
		if floats[i] {
			floating += 1
		}
	}
	if floating == 0 {
		return .Integer
	}
	if floating == eightbytes {
		return .Sse
	}
	// A struct with an eightbyte of each kind needs a register of each, which this
	// does not read yet.
	return .Memory
}

// va_arg_marks notes which eightbytes of an aggregate hold a floating point value,
// walking the members and the elements at the offset each one starts at.
va_arg_marks :: proc(types: ^Types, type_id: TypeId, offset: int, floats: ^[2]bool) -> bool {
	data := types_get(types, type_strip_atomic(types, type_id)).data
	#partial switch data in data {
	case RecordType:
		for field, index in types_fields(types, data) {
			if !va_arg_marks(types, field.type, offset + int(field_offset(types, data, index)), floats) {
				return false
			}
		}
		return true
	case ArrayType:
		element := int(type_size(types, data.element))
		count := int(data.count)
		for i in 0 ..< count {
			if !va_arg_marks(types, data.element, offset + i * element, floats) {
				return false
			}
		}
		return true
	case FloatType:
		if eightbyte := offset / 8; eightbyte < 2 {
			floats[eightbyte] = true
		}
		return true
	case ComplexType:
		// A complex value is two reals of its own kind, so the ABI hands it over in
		// the SSE registers while it fits in two eightbytes, which a float and a
		// double do and a long double, at four, does not (3.5.7).
		size := int(type_size(types, type_id))
		if size > 16 {
			return true
		}
		for eightbyte in 0 ..< (size + 7) / 8 {
			if index := offset / 8 + eightbyte; index < 2 {
				floats[index] = true
			}
		}
		return true
	}
	return true
}
