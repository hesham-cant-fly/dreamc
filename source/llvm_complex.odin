package main

// Complex numbers, which LLVM has no instructions for: a complex value is a
// struct of its two parts, and every operation is the arithmetic on the parts
// that C's arithmetic on complex numbers means (6.5.5, G).
//
// Adding and subtracting work part by part; multiplying and dividing use the
// formulas of the standard's informative annex; and a comparison compares both
// parts, since a complex number is equal to another only when both are.

// llvm_complex_element is the type of one part of a complex type.
llvm_complex_element :: proc(l: ^Llvm, type_id: TypeId) -> TypeId {
	types := &l.c.pool.types
	data := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(ComplexType)
	return types_intern(types, FloatType{kind = data.kind})
}

// llvm_complex_parts splits a complex value into its two parts.
llvm_complex_parts :: proc(l: ^Llvm, value: LLVMValueRef) -> (real, imaginary: LLVMValueRef) {
	real = LLVMBuildExtractValue(l.builder, value, 0, "")
	imaginary = LLVMBuildExtractValue(l.builder, value, 1, "")
	return
}

// llvm_complex_make joins two parts into a complex value of the given type.
llvm_complex_make :: proc(l: ^Llvm, real, imaginary: LLVMValueRef, type_id: TypeId) -> LLVMValueRef {
	made := LLVMConstNull(llvm_type(l, type_id))
	made = LLVMBuildInsertValue(l.builder, made, real, 0, "")
	return LLVMBuildInsertValue(l.builder, made, imaginary, 1, "")
}

// llvm_complex_convert converts a value to or from a complex type: a real
// becomes a complex number with a zero imaginary part, a complex number becomes
// the real part, and two complex numbers of different widths have their parts
// converted.
llvm_complex_convert :: proc(l: ^Llvm, value: LLVMValueRef, from, to: TypeId) -> LLVMValueRef {
	types := &l.c.pool.types
	from_complex := llvm_is_complex(types, from)
	to_complex := llvm_is_complex(types, to)
	if from_complex && to_complex {
		real, imaginary := llvm_complex_parts(l, value)
		target := llvm_complex_element(l, to)
		return llvm_complex_make(
			l,
			llvm_convert(l, real, llvm_complex_element(l, from), target),
			llvm_convert(l, imaginary, llvm_complex_element(l, from), target),
			to,
		)
	}
	if to_complex {
		target := llvm_complex_element(l, to)
		real := llvm_convert(l, value, from, target)
		return llvm_complex_make(l, real, LLVMConstReal(llvm_type(l, target), 0), to)
	}
	real, _ := llvm_complex_parts(l, value)
	return llvm_convert(l, real, llvm_complex_element(l, from), to)
}

// llvm_complex_negate is the negative of a complex value.
llvm_complex_negate :: proc(l: ^Llvm, value: LLVMValueRef, type_id: TypeId) -> LLVMValueRef {
	real, imaginary := llvm_complex_parts(l, value)
	return llvm_complex_make(l, LLVMBuildFNeg(l.builder, real, ""), LLVMBuildFNeg(l.builder, imaginary, ""), type_id)
}

// llvm_complex_binary builds an operation on two complex values. Both sides are
// converted to the complex type of the result first.
llvm_complex_binary :: proc(l: ^Llvm, node: NodeId, expression: BinaryExpr) -> LLVMValueRef {
	types := &l.c.pool.types
	left_type := l.c.ast.nodes[expression.left].type
	right_type := l.c.ast.nodes[expression.right].type
	result_type := l.c.ast.nodes[node].type
	operand_type := result_type
	if !llvm_is_complex(types, operand_type) {
		// A comparison gives an int, so the two sides are converted to the wider of
		// the two complex types.
		operand_type = llvm_is_complex(types, left_type) ? left_type : right_type
	}
	left := llvm_convert(l, llvm_value(l, expression.left), left_type, operand_type)
	right := llvm_convert(l, llvm_value(l, expression.right), right_type, operand_type)
	return llvm_complex_apply(l, node, expression.op, left, right, operand_type)
}

// llvm_complex_apply builds an operation on two complex values of the same type.
llvm_complex_apply :: proc(l: ^Llvm, node: NodeId, op: BinaryOp, left, right: LLVMValueRef, operand_type: TypeId) -> LLVMValueRef {
	ar, ai := llvm_complex_parts(l, left)
	br, bi := llvm_complex_parts(l, right)
	#partial switch op {
	case .Add:
		return llvm_complex_make(l, LLVMBuildFAdd(l.builder, ar, br, ""), LLVMBuildFAdd(l.builder, ai, bi, ""), operand_type)
	case .Sub:
		return llvm_complex_make(l, LLVMBuildFSub(l.builder, ar, br, ""), LLVMBuildFSub(l.builder, ai, bi, ""), operand_type)
	case .Mul:
		real := LLVMBuildFSub(l.builder, LLVMBuildFMul(l.builder, ar, br, ""), LLVMBuildFMul(l.builder, ai, bi, ""), "")
		imaginary := LLVMBuildFAdd(l.builder, LLVMBuildFMul(l.builder, ar, bi, ""), LLVMBuildFMul(l.builder, ai, br, ""), "")
		return llvm_complex_make(l, real, imaginary, operand_type)
	case .Div:
		denominator := LLVMBuildFAdd(l.builder, LLVMBuildFMul(l.builder, br, br, ""), LLVMBuildFMul(l.builder, bi, bi, ""), "")
		real := LLVMBuildFDiv(l.builder, LLVMBuildFAdd(l.builder, LLVMBuildFMul(l.builder, ar, br, ""), LLVMBuildFMul(l.builder, ai, bi, ""), ""), denominator, "")
		imaginary := LLVMBuildFDiv(l.builder, LLVMBuildFSub(l.builder, LLVMBuildFMul(l.builder, ai, br, ""), LLVMBuildFMul(l.builder, ar, bi, ""), ""), denominator, "")
		return llvm_complex_make(l, real, imaginary, operand_type)
	case .Equal, .NotEqual:
		real_equal := LLVMBuildFCmp(l.builder, .OEQ, ar, br, "")
		imaginary_equal := LLVMBuildFCmp(l.builder, .OEQ, ai, bi, "")
		if op == .Equal {
			both := LLVMBuildAnd(l.builder, real_equal, imaginary_equal, "")
			return LLVMBuildZExt(l.builder, both, llvm_type(l, TYPE_INT), "")
		}
		different := LLVMBuildOr(l.builder, LLVMBuildNot(l.builder, real_equal, ""), LLVMBuildNot(l.builder, imaginary_equal, ""), "")
		return LLVMBuildZExt(l.builder, different, llvm_type(l, TYPE_INT), "")
	}
	codegen_error(l.c, node, "this operator is not supported for complex numbers")
	return nil
}
