package main

// Conversions between C types, in LLVM's terms. An integer of one width becomes
// an integer of another by a sign extending, zero extending or truncating
// instruction, depending on whether the source type holds signed values; a
// float becomes an integer by a rounding instruction, an integer becomes a
// float the same way, and a pointer becomes a pointer with nothing to do at all,
// since every LLVM pointer is the same type.

// llvm_bool reports whether a type is _Bool, which is an integer of one byte
// holding 0 or 1.
llvm_bool :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(BoolType)
	return ok
}

// llvm_signed reports whether a type holds signed values, which is what decides
// between a sign extending and a zero extending conversion.
llvm_signed :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return true
	}
	#partial switch data in types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data {
	case IntType:
		return data.is_signed
	case BoolType, PointerType, ArrayType, FunctionType:
		return false
	}
	return true
}

// llvm_is_integer reports whether a type is an integer type, _Bool and enums
// included.
llvm_is_integer :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	#partial switch data in types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data {
	case IntType, BoolType, EnumeratedType:
		return true
	}
	return false
}

// llvm_is_float reports whether a type is a floating point type.
llvm_is_float :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(FloatType)
	return ok
}

// llvm_is_complex reports whether a type is a _Complex type.
llvm_is_complex :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(ComplexType)
	return ok
}

// llvm_is_record reports whether a type is a struct or a union.
llvm_is_record :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(RecordType)
	return ok
}

// llvm_is_atomic reports whether a type is an atomic type.
llvm_is_atomic :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	t := types_get(types, type_id)
	if _, ok := t.data.(AtomicOf); ok {
		return true
	}
	return .Atomic in t.qualifiers
}

// llvm_convert turns a value from one C type into another.
llvm_convert :: proc(l: ^Llvm, value: LLVMValueRef, from: TypeId, to: TypeId) -> LLVMValueRef {
	if value == nil || from == TYPE_NONE || to == TYPE_NONE {
		return value
	}
	types := &l.c.pool.types
	from_unqualified := types_unqualified(types, type_strip_atomic(types, from))
	to_unqualified := types_unqualified(types, type_strip_atomic(types, to))
	if from_unqualified == to_unqualified {
		return value
	}
	if llvm_is_complex(types, from) || llvm_is_complex(types, to) {
		return llvm_complex_convert(l, value, from, to)
	}
	target := llvm_type(l, to)
	if llvm_bool(types, to) {
		return llvm_build_bool(l, value, from)
	}
	switch {
	case llvm_is_integer(types, from) && llvm_is_integer(types, to):
		return llvm_convert_integer(l, value, from, to, target)
	case llvm_is_float(types, from) && llvm_is_float(types, to):
		return llvm_convert_float(l, value, from, to, target)
	case llvm_is_integer(types, from) && llvm_is_float(types, to):
		if llvm_signed(types, from) {
			return LLVMBuildSIToFP(l.builder, value, target, "")
		}
		return LLVMBuildUIToFP(l.builder, value, target, "")
	case llvm_is_float(types, from) && llvm_is_integer(types, to):
		if llvm_signed(types, to) {
			return LLVMBuildFPToSI(l.builder, value, target, "")
		}
		return LLVMBuildFPToUI(l.builder, value, target, "")
	case type_is_array(types, from) && type_is_pointer(types, to):
		// An array stands for a pointer to its first element here too (6.3.2.1).
		return llvm_decay(l, value, from)
	case type_is_pointer(types, from) && type_is_pointer(types, to):
		return value
	case (type_is_pointer(types, from) || type_is_array(types, from)) && llvm_is_integer(types, to):
		// An array decays first, then its address becomes the integer (6.3.2.1).
		pointer := type_is_array(types, from) ? llvm_decay(l, value, from) : value
		return LLVMBuildPtrToInt(l.builder, pointer, target, "")
	case llvm_is_integer(types, from) && type_is_pointer(types, to):
		return LLVMBuildIntToPtr(l.builder, value, target, "")
	}
	return value
}

// llvm_convert_integer widens, narrows or keeps an integer, extending it
// according to the signedness of the type it comes from.
llvm_convert_integer :: proc(l: ^Llvm, value: LLVMValueRef, from, to: TypeId, target: LLVMTypeRef) -> LLVMValueRef {
	types := &l.c.pool.types
	from_width := type_size(types, from) * 8
	to_width := type_size(types, to) * 8
	if from_width == to_width {
		return value
	}
	if from_width > to_width {
		return LLVMBuildTrunc(l.builder, value, target, "")
	}
	if llvm_signed(types, from) {
		return LLVMBuildSExt(l.builder, value, target, "")
	}
	return LLVMBuildZExt(l.builder, value, target, "")
}

// llvm_convert_float widens or narrows a floating point value.
llvm_convert_float :: proc(l: ^Llvm, value: LLVMValueRef, from, to: TypeId, target: LLVMTypeRef) -> LLVMValueRef {
	if type_size(&l.c.pool.types, from) == type_size(&l.c.pool.types, to) {
		return value
	}
	if type_size(&l.c.pool.types, from) > type_size(&l.c.pool.types, to) {
		return LLVMBuildFPTrunc(l.builder, value, target, "")
	}
	return LLVMBuildFPExt(l.builder, value, target, "")
}

// llvm_build_bool turns a value into a _Bool: zero stays zero and everything
// else becomes one (6.3.1.2).
llvm_build_bool :: proc(l: ^Llvm, value: LLVMValueRef, from: TypeId) -> LLVMValueRef {
	types := &l.c.pool.types
	target := llvm_type(l, TYPE_BOOL)
	if llvm_is_float(types, from) {
		return LLVMBuildZExt(l.builder, llvm_float_truth(l, value, from), target, "")
	}
	if type_is_pointer(types, from) {
		return LLVMBuildZExt(l.builder, LLVMBuildIsNotNull(l.builder, value, ""), target, "")
	}
	zero := LLVMConstInt(LLVMTypeOf(value), 0, 0)
	return LLVMBuildZExt(l.builder, LLVMBuildICmp(l.builder, .NE, value, zero, ""), target, "")
}

// llvm_truth is the value a condition tests: anything but zero is true.
llvm_truth :: proc(l: ^Llvm, value: LLVMValueRef, type_id: TypeId) -> LLVMValueRef {
	types := &l.c.pool.types
	if llvm_is_complex(types, type_id) {
		// A complex number is true when either of its parts is not zero (6.3.1.2).
		real, imaginary := llvm_complex_parts(l, value)
		element := llvm_complex_element(l, type_id)
		return LLVMBuildOr(l.builder, llvm_float_truth(l, real, element), llvm_float_truth(l, imaginary, element), "")
	}
	if llvm_is_float(types, type_id) {
		return llvm_float_truth(l, value, type_id)
	}
	if type_is_pointer(types, type_id) {
		return LLVMBuildIsNotNull(l.builder, value, "")
	}
	zero := LLVMConstInt(LLVMTypeOf(value), 0, 0)
	return LLVMBuildICmp(l.builder, .NE, value, zero, "")
}

// llvm_float_truth is whether a floating point value is not zero. A NaN is true,
// since it is not equal to zero (6.5.13).
llvm_float_truth :: proc(l: ^Llvm, value: LLVMValueRef, type_id: TypeId) -> LLVMValueRef {
	zero := LLVMConstReal(LLVMTypeOf(value), 0)
	return LLVMBuildFCmp(l.builder, .UNE, value, zero, "")
}

// llvm_condition is the value a condition needs: the expression, as a boolean.
llvm_condition :: proc(l: ^Llvm, node: NodeId) -> LLVMValueRef {
	value := llvm_value(l, node)
	if value == nil {
		return LLVMConstInt(llvm_type(l, TYPE_BOOL), 0, 0)
	}
	return llvm_truth(l, value, l.c.ast.nodes[node].type)
}
