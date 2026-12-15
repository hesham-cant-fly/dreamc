package main

import "llvm"

// Unary and binary operators, assignment and the conditional expression, in
// LLVM's terms: an operator is an instruction of the same width as its operands,
// and C's rule that both sides of a binary operator are first converted to their
// common type is followed by converting each side to that type before the
// instruction is built (6.3.1.8).
//
// Pointer arithmetic steps by whole elements, so the integer side is multiplied
// by the size of what the pointer points at, and two pointers subtracted give
// the number of elements between them (6.5.6).

// llvm_unary builds the value of a unary expression.
llvm_unary :: proc(l: ^Llvm, node: NodeId, expression: UnaryExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	#partial switch expression.op {
	case .AddressOf:
		return llvm_address(l, expression.operand)
	case .Deref:
		value := llvm_value(l, expression.operand)
		if type_is_array(types, l.c.ast.nodes[node].type) {
			return value
		}
		return llvm_load(l, value, l.c.ast.nodes[node].type)
	case .Plus:
		// The operand is promoted first, so +c on an unsigned char is (int)c.
		return llvm_convert(l, llvm_value(l, expression.operand), l.c.ast.nodes[expression.operand].type, l.c.ast.nodes[node].type)
	case .Minus:
		if llvm_is_complex(types, l.c.ast.nodes[node].type) {
			return llvm_complex_negate(l, llvm_value(l, expression.operand), l.c.ast.nodes[node].type)
		}
		// The operand is promoted first, so -c on an unsigned char negates an int.
		value := llvm_convert(l, llvm_value(l, expression.operand), l.c.ast.nodes[expression.operand].type, l.c.ast.nodes[node].type)
		if llvm_is_float(types, l.c.ast.nodes[node].type) {
			return llvm.LLVMBuildFNeg(l.builder, value, "")
		}
		return llvm.LLVMBuildNeg(l.builder, value, "")
	case .BitNot:
		// The operand is promoted first, so ~c on an unsigned char is ~(int)c.
		promoted := llvm_convert(l, llvm_value(l, expression.operand), l.c.ast.nodes[expression.operand].type, l.c.ast.nodes[node].type)
		return llvm.LLVMBuildNot(l.builder, promoted, "")
	case .LogicalNot:
		truth := llvm_condition(l, expression.operand)
		one := llvm.LLVMConstInt(llvm.LLVMTypeOf(truth), 1, 0)
		flipped := llvm.LLVMBuildXor(l.builder, truth, one, "")
		return llvm.LLVMBuildZExt(l.builder, flipped, llvm_type(l, l.c.ast.nodes[node].type), "")
	case .PreIncrement, .PreDecrement, .PostIncrement, .PostDecrement:
		return llvm_increment(l, node, expression)
	}
	codegen_error(l.c, node, "this operator is not supported by the LLVM backend yet")
	return nil
}

// llvm_increment adds one to an object, or takes one away, and leaves the value
// it had or the value it has now, as the operator says. A pointer steps by whole
// elements.
llvm_increment :: proc(l: ^Llvm, node: NodeId, expression: UnaryExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	operand_type := l.c.ast.nodes[expression.operand].type
	// The sign is the operator's: one step is added by ++ and taken away by --, so
	// the step itself is always one.
	adding := expression.op == .PreIncrement || expression.op == .PostIncrement
	if llvm_is_atomic(types, operand_type) && llvm_is_integer(types, operand_type) {
		return llvm_atomic_increment(l, expression, type_strip_atomic(types, operand_type))
	}
	step: i64 = 1
	address := llvm_address(l, expression.operand)
	old := llvm_load_object(l, expression.operand, address)
	if llvm_is_float(types, operand_type) {
		amount := llvm.LLVMConstReal(llvm_type(l, operand_type), f64(step))
		made := adding ? llvm.LLVMBuildFAdd(l.builder, old, amount, "") : llvm.LLVMBuildFSub(l.builder, old, amount, "")
		llvm_store_object(l, expression.operand, address, made, operand_type)
		return llvm_increment_result(expression.op, old, made, operand_type)
	}
	amount: llvm.LLVMValueRef
	if type_is_pointer(types, operand_type) || type_is_array(types, operand_type) {
		// A pointer steps by whole elements, so its address is stepped as a number.
		size := i64(type_size(types, llvm_element_type(types, operand_type)))
		integer_type := llvm_type(l, TYPE_LLONG)
		base := llvm.LLVMBuildPtrToInt(l.builder, old, integer_type, "")
		amount = llvm.LLVMConstInt(integer_type, u64(step * size), 1)
		sum := adding ? llvm.LLVMBuildAdd(l.builder, base, amount, "") : llvm.LLVMBuildSub(l.builder, base, amount, "")
		made := llvm.LLVMBuildIntToPtr(l.builder, sum, llvm_type(l, operand_type), "")
		llvm_store_object(l, expression.operand, address, made, operand_type)
		return llvm_increment_result(expression.op, old, made, operand_type)
	} else {
		amount = llvm.LLVMConstInt(llvm_type(l, operand_type), u64(step), 1)
	}
	made := adding ? llvm.LLVMBuildAdd(l.builder, old, amount, "") : llvm.LLVMBuildSub(l.builder, old, amount, "")
	// A _Bool keeps 0 or 1 whatever the step was (6.3.1.2, 6.5.2.4).
	if llvm_bool(types, operand_type) {
		made = llvm_build_bool(l, made, operand_type)
	}
	llvm_store_object(l, expression.operand, address, made, operand_type)
	return llvm_increment_result(expression.op, old, made, operand_type)
}

// llvm_increment_result is what an increment expression is worth: the value
// before it for a postfix one, the value after it for a prefix one.
llvm_increment_result :: proc(op: UnaryOp, old, made: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	#partial switch op {
	case .PostIncrement, .PostDecrement:
		return old
	}
	return made
}

// llvm_element_type is the type an index of an array or a pointer selects.
llvm_element_type :: proc(types: ^Types, type_id: TypeId) -> TypeId {
	#partial switch data in types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data {
	case PointerType:
		return data.pointee
	case ArrayType:
		return data.element
	}
	return TYPE_INT
}

// llvm_binary builds the value of a binary expression.
llvm_binary :: proc(l: ^Llvm, node: NodeId, expression: BinaryExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	#partial switch expression.op {
	case .LogicalAnd:
		return llvm_logical(l, expression, false)
	case .LogicalOr:
		return llvm_logical(l, expression, true)
	}
	left_type := l.c.ast.nodes[expression.left].type
	right_type := l.c.ast.nodes[expression.right].type
	if llvm_is_complex(types, left_type) || llvm_is_complex(types, right_type) {
		return llvm_complex_binary(l, node, expression)
	}
	if value, handled := llvm_pointer_arithmetic(l, node, expression, left_type, right_type); handled {
		return value
	}
	operand_type := sema_usual_arithmetic(l.c.sema, left_type, right_type)
	// A pointer takes part in a comparison as a pointer, and an array stands for a
	// pointer to its first element (6.5.9, 6.3.2.1).
	if type_is_pointer(types, left_type) || type_is_array(types, left_type) {
		operand_type = type_decay(types, left_type)
	} else if type_is_pointer(types, right_type) || type_is_array(types, right_type) {
		operand_type = type_decay(types, right_type)
	}
	left := llvm_convert(l, llvm_value(l, expression.left), left_type, operand_type)
	right := llvm_convert(l, llvm_value(l, expression.right), right_type, operand_type)
	if llvm_is_float(types, operand_type) {
		return llvm_float_binary(l, expression.op, left, right, operand_type)
	}
	return llvm_integer_binary(l, expression.op, left, right, operand_type)
}
