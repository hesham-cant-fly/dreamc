package main

import "llvm"

// Assignment, compound assignment and the conditional expression.

// llvm_assign builds "a = b" and its relatives. An object that is a struct or a
// union is copied as a whole, which is one store of the aggregate value; a
// bit-field is written back into its storage unit.
llvm_assign :: proc(l: ^Llvm, node: NodeId, expression: AssignExpr) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	target_type := l.c.ast.nodes[expression.target].type
	if expression.op != .Assign {
		return llvm_compound_assign(l, expression, target_type)
	}
	address := llvm_address(l, expression.target)
	if address == nil {
		return nil
	}
	value := llvm_value(l, expression.value)
	if value == nil {
		return nil
	}
	if llvm_is_record(types, target_type) || type_is_array(types, target_type) {
		llvm.LLVMBuildStore(l.builder, value, address)
		return value
	}
	converted := llvm_convert(l, value, l.c.ast.nodes[expression.value].type, target_type)
	llvm_store_object(l, expression.target, address, converted, target_type)
	if llvm_is_bit_field(l, expression.target) {
		return llvm_load_object(l, expression.target, address)
	}
	return converted
}

// llvm_compound_assign builds "a += b": the object is read, the operation is
// built on the value and the right side, and the result is stored back. A
// pointer steps by whole elements, as it does with a plain + (6.5.16).
llvm_compound_assign :: proc(l: ^Llvm, expression: AssignExpr, target_type: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	if llvm_is_atomic(types, target_type) && llvm_is_integer(types, target_type) {
		return llvm_atomic_compound(l, expression, target_type)
	}
	address := llvm_address(l, expression.target)
	if address == nil {
		return nil
	}
	old := llvm_load_object(l, expression.target, address)
	right := llvm_value(l, expression.value)
	right_type := l.c.ast.nodes[expression.value].type
	if llvm_is_complex(types, target_type) {
		operand := llvm_convert(l, right, right_type, target_type)
		made := llvm_complex_apply(l, NULL_NODE, llvm_binary_op(expression.op), old, operand, target_type)
		llvm_store(l, address, made, target_type)
		return made
	}
	made: llvm.LLVMValueRef
	if type_is_pointer(types, target_type) && (expression.op == .AddAssign || expression.op == .SubAssign) {
		size := i64(type_size(types, llvm_element_type(types, target_type)))
		step := llvm_multiply_by(l, llvm_convert(l, right, right_type, TYPE_LLONG), size)
		// An address is stepped by whole elements, which is integer arithmetic on
		// the address itself.
		address_value := llvm.LLVMBuildPtrToInt(l.builder, old, llvm_type(l, TYPE_LLONG), "")
		sum := expression.op == .AddAssign ? llvm.LLVMBuildAdd(l.builder, address_value, step, "") : llvm.LLVMBuildSub(l.builder, address_value, step, "")
		made = llvm.LLVMBuildIntToPtr(l.builder, sum, llvm_type(l, target_type), "")
	} else if expression.op == .ShiftLeftAssign || expression.op == .ShiftRightAssign {
		// A shift promotes each side on its own, and the result has the type of the
		// left one (6.5.7).
		left_type := sema_usual_arithmetic(l.c.sema, target_type, target_type)
		operand := llvm_convert(l, right, right_type, left_type)
		made = llvm_integer_binary(l, llvm_binary_op(expression.op), llvm_convert(l, old, target_type, left_type), operand, left_type)
		made = llvm_convert(l, made, left_type, target_type)
	} else {
		// The operation itself is done in the type its two operands convert to, and
		// only the result is converted to the object's type: "i -= 1.5" subtracts in
		// double, where converting 1.5 to int first would subtract one (6.5.16.2p3).
		common := sema_usual_arithmetic(l.c.sema, target_type, right_type)
		left := llvm_convert(l, old, target_type, common)
		operand := llvm_convert(l, right, right_type, common)
		if llvm_is_float(types, common) {
			made = llvm_float_binary(l, llvm_binary_op(expression.op), left, operand, common)
		} else {
			made = llvm_integer_binary(l, llvm_binary_op(expression.op), left, operand, common)
		}
		made = llvm_convert(l, made, common, target_type)
	}
	llvm_store_object(l, expression.target, address, made, target_type)
	return llvm_load_object(l, expression.target, address)
}

// llvm_binary_op is the binary operator a compound assignment applies.
llvm_binary_op :: proc(op: AssignOp) -> BinaryOp {
	switch op {
	case .MulAssign:
		return .Mul
	case .DivAssign:
		return .Div
	case .ModAssign:
		return .Mod
	case .AddAssign:
		return .Add
	case .SubAssign:
		return .Sub
	case .ShiftLeftAssign:
		return .ShiftLeft
	case .ShiftRightAssign:
		return .ShiftRight
	case .BitAndAssign:
		return .BitAnd
	case .BitXorAssign:
		return .BitXor
	case .BitOrAssign:
		return .BitOr
	case .Assign:
		return .Add
	}
	return .Add
}

// llvm_conditional builds "a ? b : c". Both sides write their value to one slot,
// which is then read: the two are only different paths through the same code.
llvm_conditional :: proc(l: ^Llvm, node: NodeId, expression: CondExpr) -> llvm.LLVMValueRef {
	// The type of the conditional itself: a pointer beside a null pointer constant is
	// a pointer, and a struct beside a struct is a struct (6.5.15).
	type_id := l.c.ast.nodes[node].type
	if type_id == TYPE_VOID {
		// A conditional whose arms are void has no value to carry: both sides are
		// built for what they do, and nothing is stored or loaded.
		then_block := llvm_new_block(l, "cond.then")
		else_block := llvm_new_block(l, "cond.else")
		after := llvm_new_block(l, "cond.end")
		condition := llvm_condition(l, expression.cond)
		llvm.LLVMBuildCondBr(l.builder, condition, then_block, else_block)
		llvm.LLVMPositionBuilderAtEnd(l.builder, then_block)
		llvm_value(l, expression.then_expr)
		llvm.LLVMBuildBr(l.builder, after)
		llvm.LLVMPositionBuilderAtEnd(l.builder, else_block)
		llvm_value(l, expression.else_expr)
		llvm.LLVMBuildBr(l.builder, after)
		llvm.LLVMPositionBuilderAtEnd(l.builder, after)
		return nil
	}
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), "conditional")
	then_block := llvm_new_block(l, "cond.then")
	else_block := llvm_new_block(l, "cond.else")
	after := llvm_new_block(l, "cond.end")
	condition := llvm_condition(l, expression.cond)
	llvm.LLVMBuildCondBr(l.builder, condition, then_block, else_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, then_block)
	then_value := llvm_value(l, expression.then_expr)
	llvm.LLVMBuildStore(l.builder, llvm_convert(l, then_value, l.c.ast.nodes[expression.then_expr].type, type_id), slot)
	llvm.LLVMBuildBr(l.builder, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, else_block)
	else_value := llvm_value(l, expression.else_expr)
	llvm.LLVMBuildStore(l.builder, llvm_convert(l, else_value, l.c.ast.nodes[expression.else_expr].type, type_id), slot)
	llvm.LLVMBuildBr(l.builder, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
	return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), slot, "")
}

// llvm_generic builds the association of a _Generic that the checker chose: it
// typed that one and left the others untyped.
llvm_generic :: proc(l: ^Llvm, expression: GenericExpr) -> llvm.LLVMValueRef {
	for association in ast_list(l.c.ast, expression.associations) {
		data := l.c.ast.nodes[association].data.(GenericAssoc)
		if l.c.ast.nodes[data.value].type != TYPE_NONE {
			return llvm_value(l, data.value)
		}
	}
	return nil
}

// llvm_sizeof is the size of an expression's type. A variable length array only
// knows its size while the function runs, and its declaration kept that size.
llvm_sizeof :: proc(l: ^Llvm, expression: SizeofExpr) -> llvm.LLVMValueRef {
	// A variable length array only knows its size while the function runs, and its
	// declaration kept that size; an element of one, or a type that holds one, is
	// worked out from the bounds.
	if symbol := l.c.ast.nodes[expression.operand].symbol; symbol != NO_SYMBOL {
		if size, is_vla := l.vla_sizes[symbol]; is_vla {
			return size
		}
	}
	if llvm_is_vla_type(&l.c.pool.types, l.c.ast.nodes[expression.operand].type) {
		return llvm_type_size(l, l.c.ast.nodes[expression.operand].type)
	}
	return llvm.LLVMConstInt(llvm_type(l, TYPE_ULONG), type_size(&l.c.pool.types, l.c.ast.nodes[expression.operand].type), 0)
}
