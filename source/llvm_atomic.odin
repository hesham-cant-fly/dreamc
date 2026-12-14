package main

// Atomic objects. An _Atomic object is read and written as one operation: a
// compound assignment, ++ or -- is a read, a modification and a write that no
// other thread can see half done, which LLVM builds as an atomic read-modify-
// write instruction, or as a compare-and-exchange retried until it goes through
// when there is no instruction for the operation (7.17).

// llvm_atomic_compound builds "a += b" and its relatives on an _Atomic object.
llvm_atomic_compound :: proc(l: ^Llvm, expression: AssignExpr, target_type: TypeId) -> LLVMValueRef {
	address := llvm_address(l, expression.target)
	right := llvm_convert(l, llvm_value(l, expression.value), l.c.ast.nodes[expression.value].type, target_type)
	element := llvm_type(l, target_type)
	op := expression.op
	#partial switch op {
	case .AddAssign:
		return LLVMBuildAtomicRMW(l.builder, .Add, address, right, .SequentiallyConsistent, 0)
	case .SubAssign:
		return LLVMBuildAtomicRMW(l.builder, .Sub, address, right, .SequentiallyConsistent, 0)
	case .BitAndAssign:
		return LLVMBuildAtomicRMW(l.builder, .And, address, right, .SequentiallyConsistent, 0)
	case .BitOrAssign:
		return LLVMBuildAtomicRMW(l.builder, .Or, address, right, .SequentiallyConsistent, 0)
	case .BitXorAssign:
		return LLVMBuildAtomicRMW(l.builder, .Xor, address, right, .SequentiallyConsistent, 0)
	}
	_ = element
	// Multiplication, division, the remainder and the shifts have no instruction
	// of their own: the value is read, changed and written back with an
	// exchange that fails when another thread got there first, and the whole
	// thing is tried again.
	return llvm_atomic_retry(l, address, right, op, target_type)
}

// llvm_atomic_retry changes an atomic object by reading it, changing the value
// and exchanging it, until the exchange finds the value it read still there.
llvm_atomic_retry :: proc(l: ^Llvm, address: LLVMValueRef, right: LLVMValueRef, op: AssignOp, type_id: TypeId) -> LLVMValueRef {
	types := &l.c.pool.types
	element := llvm_type(l, type_id)
	slot := LLVMBuildAlloca(l.builder, element, "atomic")
	LLVMBuildStore(l.builder, LLVMBuildLoad2(l.builder, element, address, ""), slot)
	loop := llvm_new_block(l, "atomic.loop")
	done := llvm_new_block(l, "atomic.done")
	LLVMBuildBr(l.builder, loop)
	LLVMPositionBuilderAtEnd(l.builder, loop)
	current := LLVMBuildLoad2(l.builder, element, slot, "")
	changed: LLVMValueRef
	if llvm_is_float(types, type_id) {
		changed = llvm_float_binary(l, llvm_binary_op(op), current, right, type_id)
	} else {
		changed = llvm_integer_binary(l, llvm_binary_op(op), current, right, type_id)
	}
	exchange := LLVMBuildAtomicCmpXchg(l.builder, address, current, changed, .SequentiallyConsistent, .SequentiallyConsistent, 0)
	seen := LLVMBuildExtractValue(l.builder, exchange, 0, "")
	succeeded := LLVMBuildExtractValue(l.builder, exchange, 1, "")
	LLVMBuildStore(l.builder, LLVMBuildSelect(l.builder, succeeded, changed, seen, ""), slot)
	LLVMBuildCondBr(l.builder, succeeded, done, loop)
	LLVMPositionBuilderAtEnd(l.builder, done)
	return LLVMBuildLoad2(l.builder, element, slot, "")
}

// llvm_atomic_increment builds ++ and -- on an _Atomic object, which is one
// atomic addition.
llvm_atomic_increment :: proc(l: ^Llvm, expression: UnaryExpr, type_id: TypeId) -> LLVMValueRef {
	address := llvm_address(l, expression.operand)
	adding := expression.op == .PreIncrement || expression.op == .PostIncrement
	one := LLVMConstInt(llvm_type(l, type_id), 1, 1)
	old := LLVMBuildAtomicRMW(l.builder, adding ? .Add : .Sub, address, one, .SequentiallyConsistent, 0)
	#partial switch expression.op {
	case .PostIncrement, .PostDecrement:
		return old
	}
	// A prefix increment is worth the value after the change, which is the one
	// that was written.
	return adding ? LLVMBuildAdd(l.builder, old, one, "") : LLVMBuildSub(l.builder, old, one, "")
}
