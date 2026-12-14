package main

import "llvm"

// The rest of the binary operators: the integer and floating point instructions,
// pointer arithmetic, && and ||, and the helpers that read and write an object
// through its address.

// llvm_pointer_arithmetic builds "p + i", "i + p", "p - i" and "p - q". The
// integer side is multiplied by the size of what the pointer points at, and two
// pointers subtracted are divided by it, so the result counts elements (6.5.6).
// It returns whether the expression was pointer arithmetic at all.
llvm_pointer_arithmetic :: proc(
	l: ^Llvm,
	node: NodeId,
	expression: BinaryExpr,
	left_type, right_type: TypeId,
) -> (value: llvm.LLVMValueRef, handled: bool) {
	types := &l.c.pool.types
	if expression.op != .Add && expression.op != .Sub {
		return nil, false
	}
	left_pointer := type_is_pointer(types, left_type) || type_is_array(types, left_type)
	right_pointer := type_is_pointer(types, right_type) || type_is_array(types, right_type)
	if !left_pointer && !right_pointer {
		return nil, false
	}
	if left_pointer && right_pointer {
		return llvm_pointer_difference(l, expression, left_type), true
	}
	return llvm_pointer_step(l, node, expression, left_pointer), true
}

// llvm_pointer_difference is the distance between two pointers, counted in elements
// of the type they point at (6.5.6p9).
@(private = "file")
llvm_pointer_difference :: proc(l: ^Llvm, expression: BinaryExpr, left_type: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	integer_type := llvm_type(l, TYPE_LLONG)
	left := llvm.LLVMBuildPtrToInt(l.builder, llvm_value(l, expression.left), integer_type, "")
	right := llvm.LLVMBuildPtrToInt(l.builder, llvm_value(l, expression.right), integer_type, "")
	distance := llvm.LLVMBuildSub(l.builder, left, right, "")
	element := llvm_element_type(types, left_type)
	if llvm_is_vla_type(types, element) {
		return llvm.LLVMBuildSDiv(l.builder, distance, llvm_type_size(l, element), "")
	}
	return llvm_divide_by(l, distance, i64(type_size(types, element)))
}

// llvm_pointer_step adds an integer to a pointer or subtracts it, which steps by
// whole elements of the type the pointer points at; "i + p" steps the same way
// "p + i" does (6.5.6p8).
@(private = "file")
llvm_pointer_step :: proc(l: ^Llvm, node: NodeId, expression: BinaryExpr, left_pointer: bool) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	integer_type := llvm_type(l, TYPE_LLONG)
	pointer_type := llvm_type(l, l.c.ast.nodes[node].type)
	pointer_node := expression.left
	integer_node := expression.right
	if !left_pointer {
		pointer_node = expression.right
		integer_node = expression.left
	}
	pointer_type_id := l.c.ast.nodes[pointer_node].type
	pointer := llvm_value(l, pointer_node)
	if type_is_array(types, pointer_type_id) {
		pointer = llvm_decay(l, pointer, pointer_type_id)
	}
	count := llvm_convert(l, llvm_value(l, integer_node), l.c.ast.nodes[integer_node].type, TYPE_LLONG)
	element := llvm_element_type(types, pointer_type_id)
	step: llvm.LLVMValueRef
	if llvm_is_vla_type(types, element) {
		step = llvm.LLVMBuildMul(l.builder, count, llvm_type_size(l, element), "")
	} else {
		step = llvm_multiply_by(l, count, i64(type_size(types, element)))
	}
	base := llvm.LLVMBuildPtrToInt(l.builder, pointer, integer_type, "")
	sum := expression.op == .Add ? llvm.LLVMBuildAdd(l.builder, base, step, "") : llvm.LLVMBuildSub(l.builder, base, step, "")
	return llvm.LLVMBuildIntToPtr(l.builder, sum, pointer_type, "")
}

// llvm_multiply_by multiplies an integer value by a constant, and leaves it
// alone when the constant is one.
llvm_multiply_by :: proc(l: ^Llvm, value: llvm.LLVMValueRef, amount: i64) -> llvm.LLVMValueRef {
	if amount == 1 {
		return value
	}
	return llvm.LLVMBuildMul(l.builder, value, llvm.LLVMConstInt(llvm.LLVMTypeOf(value), u64(amount), 1), "")
}

// llvm_divide_by divides a signed integer value by a constant, and leaves it
// alone when the constant is one.
llvm_divide_by :: proc(l: ^Llvm, value: llvm.LLVMValueRef, amount: i64) -> llvm.LLVMValueRef {
	if amount == 1 {
		return value
	}
	return llvm.LLVMBuildSDiv(l.builder, value, llvm.LLVMConstInt(llvm.LLVMTypeOf(value), u64(amount), 1), "")
}

// llvm_decay turns an array into the pointer to its first element, which is what
// an array stands for in an expression (6.3.2.1).
llvm_decay :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	zero := llvm.LLVMConstInt(llvm_type(l, TYPE_LLONG), 0, 0)
	return llvm.LLVMBuildGEP2(l.builder, llvm_type(l, type_id), address, &zero, 1, "")
}

// llvm_integer_binary builds an integer operation. A comparison gives an int,
// which is what C says the value of a comparison is (6.5.8).
llvm_integer_binary :: proc(l: ^Llvm, op: BinaryOp, left, right: llvm.LLVMValueRef, operand_type: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	signed := llvm_signed(types, operand_type)
	#partial switch op {
	case .Add:
		return llvm.LLVMBuildAdd(l.builder, left, right, "")
	case .Sub:
		return llvm.LLVMBuildSub(l.builder, left, right, "")
	case .Mul:
		return llvm.LLVMBuildMul(l.builder, left, right, "")
	case .Div:
		return signed ? llvm.LLVMBuildSDiv(l.builder, left, right, "") : llvm.LLVMBuildUDiv(l.builder, left, right, "")
	case .Mod:
		return signed ? llvm.LLVMBuildSRem(l.builder, left, right, "") : llvm.LLVMBuildURem(l.builder, left, right, "")
	case .BitAnd:
		return llvm.LLVMBuildAnd(l.builder, left, right, "")
	case .BitOr:
		return llvm.LLVMBuildOr(l.builder, left, right, "")
	case .BitXor:
		return llvm.LLVMBuildXor(l.builder, left, right, "")
	case .ShiftLeft:
		return llvm.LLVMBuildShl(l.builder, left, llvm_shift_amount(l, right, left), "")
	case .ShiftRight:
		amount := llvm_shift_amount(l, right, left)
		return signed ? llvm.LLVMBuildAShr(l.builder, left, amount, "") : llvm.LLVMBuildLShr(l.builder, left, amount, "")
	case .Equal, .NotEqual, .Less, .Greater, .LessEqual, .GreaterEqual:
		made := llvm.LLVMBuildICmp(l.builder, llvm_int_predicate(op, signed), left, right, "")
		return llvm.LLVMBuildZExt(l.builder, made, llvm_type(l, TYPE_INT), "")
	}
	codegen_error(l.c, NULL_NODE, "this operator is not supported by the LLVM backend yet")
	return nil
}

// llvm_shift_amount is the right side of a shift as the left side's type, which
// is the width LLVM shifts in.
llvm_shift_amount :: proc(l: ^Llvm, right: llvm.LLVMValueRef, left: llvm.LLVMValueRef) -> llvm.LLVMValueRef {
	target := llvm.LLVMTypeOf(left)
	if llvm.LLVMTypeOf(right) == target {
		return right
	}
	if llvm.LLVMGetIntTypeWidth(target) > llvm.LLVMGetIntTypeWidth(llvm.LLVMTypeOf(right)) {
		return llvm.LLVMBuildZExt(l.builder, right, target, "")
	}
	return llvm.LLVMBuildTrunc(l.builder, right, target, "")
}

// llvm_int_predicate is the comparison an integer operator asks for.
llvm_int_predicate :: proc(op: BinaryOp, signed: bool) -> llvm.LLVMIntPredicate {
	#partial switch op {
	case .Equal:
		return .EQ
	case .NotEqual:
		return .NE
	case .Less:
		return signed ? .SLT : .ULT
	case .Greater:
		return signed ? .SGT : .UGT
	case .LessEqual:
		return signed ? .SLE : .ULE
	case .GreaterEqual:
		return signed ? .SGE : .UGE
	}
	return .EQ
}

// llvm_float_binary builds a floating point operation. A comparison gives an
// int, and a NaN makes every ordered comparison false (6.5.8).
llvm_float_binary :: proc(l: ^Llvm, op: BinaryOp, left, right: llvm.LLVMValueRef, operand_type: TypeId) -> llvm.LLVMValueRef {
	#partial switch op {
	case .Add:
		return llvm.LLVMBuildFAdd(l.builder, left, right, "")
	case .Sub:
		return llvm.LLVMBuildFSub(l.builder, left, right, "")
	case .Mul:
		return llvm.LLVMBuildFMul(l.builder, left, right, "")
	case .Div:
		return llvm.LLVMBuildFDiv(l.builder, left, right, "")
	case .Equal, .NotEqual, .Less, .Greater, .LessEqual, .GreaterEqual:
		made := llvm.LLVMBuildFCmp(l.builder, llvm_float_predicate(op), left, right, "")
		return llvm.LLVMBuildZExt(l.builder, made, llvm_type(l, TYPE_INT), "")
	}
	codegen_error(l.c, NULL_NODE, "this operator is not supported for floating point")
	return nil
}

// llvm_float_predicate is the comparison a floating point operator asks for.
// The ordered ones are false when either side is a NaN, which is what C says a
// comparison with a NaN is worth.
llvm_float_predicate :: proc(op: BinaryOp) -> llvm.LLVMRealPredicate {
	#partial switch op {
	case .Equal:
		return .OEQ
	case .NotEqual:
		return .UNE
	case .Less:
		return .OLT
	case .Greater:
		return .OGT
	case .LessEqual:
		return .OLE
	case .GreaterEqual:
		return .OGE
	}
	return .OEQ
}

// llvm_logical builds && and ||, which stop as soon as the answer is known.
llvm_logical :: proc(l: ^Llvm, expression: BinaryExpr, is_or: bool) -> llvm.LLVMValueRef {
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, TYPE_BOOL), "logical")
	right_block := llvm_new_block(l, is_or ? "or.right" : "and.right")
	true_block := llvm_new_block(l, is_or ? "or.true" : "and.true")
	false_block := llvm_new_block(l, is_or ? "or.false" : "and.false")
	after := llvm_new_block(l, is_or ? "or.end" : "and.end")
	left := llvm_condition(l, expression.left)
	if is_or {
		llvm.LLVMBuildCondBr(l.builder, left, true_block, right_block)
	} else {
		llvm.LLVMBuildCondBr(l.builder, left, right_block, false_block)
	}
	llvm.LLVMPositionBuilderAtEnd(l.builder, right_block)
	right := llvm_condition(l, expression.right)
	llvm.LLVMBuildCondBr(l.builder, right, true_block, false_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, true_block)
	llvm.LLVMBuildStore(l.builder, llvm.LLVMConstInt(llvm_type(l, TYPE_BOOL), 1, 0), slot)
	llvm.LLVMBuildBr(l.builder, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, false_block)
	llvm.LLVMBuildStore(l.builder, llvm.LLVMConstInt(llvm_type(l, TYPE_BOOL), 0, 0), slot)
	llvm.LLVMBuildBr(l.builder, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
	made := llvm.LLVMBuildLoad2(l.builder, llvm_type(l, TYPE_BOOL), slot, "")
	return llvm.LLVMBuildZExt(l.builder, made, llvm_type(l, TYPE_INT), "")
}

// llvm_load_object reads the object an expression names, at the address already
// worked out for it. A bit-field is read out of its storage unit.
llvm_load_object :: proc(l: ^Llvm, node: NodeId, address: llvm.LLVMValueRef) -> llvm.LLVMValueRef {
	if llvm_is_bit_field(l, node) {
		return llvm_load_bit_field_at(l, node, address)
	}
	return llvm_load(l, address, l.c.ast.nodes[node].type)
}

// llvm_store_object writes an object, through its storage unit when it is a
// bit-field.
llvm_store_object :: proc(l: ^Llvm, node: NodeId, address: llvm.LLVMValueRef, value: llvm.LLVMValueRef, type_id: TypeId) {
	if llvm_is_bit_field(l, node) {
		llvm_store_bit_field_at(l, node, address, value)
		return
	}
	llvm_store(l, address, llvm_convert(l, value, type_id, l.c.ast.nodes[node].type), type_id)
}
