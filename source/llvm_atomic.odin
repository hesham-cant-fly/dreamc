package main

import "llvm"

// Atomic objects. An _Atomic object is read and written as one operation: a
// compound assignment, ++ or -- is a read, a modification and a write that no
// other thread can see half done, which LLVM builds as an atomic read-modify-
// write instruction, or as a compare-and-exchange retried until it goes through
// when there is no instruction for the operation (7.17).

// llvm_atomic_compound builds "a += b" and its relatives on an _Atomic object.
llvm_atomic_compound :: proc(l: ^Llvm, expression: AssignExpr, target_type: TypeId) -> llvm.LLVMValueRef {
	address := llvm_address(l, expression.target)
	right := llvm_convert(l, llvm_value(l, expression.value), l.c.ast.nodes[expression.value].type, target_type)
	element := llvm_type(l, target_type)
	op := expression.op
	#partial switch op {
	case .AddAssign:
		return llvm.LLVMBuildAtomicRMW(l.builder, .Add, address, right, .SequentiallyConsistent, 0)
	case .SubAssign:
		return llvm.LLVMBuildAtomicRMW(l.builder, .Sub, address, right, .SequentiallyConsistent, 0)
	case .BitAndAssign:
		return llvm.LLVMBuildAtomicRMW(l.builder, .And, address, right, .SequentiallyConsistent, 0)
	case .BitOrAssign:
		return llvm.LLVMBuildAtomicRMW(l.builder, .Or, address, right, .SequentiallyConsistent, 0)
	case .BitXorAssign:
		return llvm.LLVMBuildAtomicRMW(l.builder, .Xor, address, right, .SequentiallyConsistent, 0)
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
llvm_atomic_retry :: proc(l: ^Llvm, address: llvm.LLVMValueRef, right: llvm.LLVMValueRef, op: AssignOp, type_id: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	element := llvm_type(l, type_id)
	slot := llvm.LLVMBuildAlloca(l.builder, element, "atomic")
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildLoad2(l.builder, element, address, ""), slot)
	loop := llvm_new_block(l, "atomic.loop")
	done := llvm_new_block(l, "atomic.done")
	llvm.LLVMBuildBr(l.builder, loop)
	llvm.LLVMPositionBuilderAtEnd(l.builder, loop)
	current := llvm.LLVMBuildLoad2(l.builder, element, slot, "")
	changed: llvm.LLVMValueRef
	if llvm_is_float(types, type_id) {
		changed = llvm_float_binary(l, llvm_binary_op(op), current, right, type_id)
	} else {
		changed = llvm_integer_binary(l, llvm_binary_op(op), current, right, type_id)
	}
	exchange := llvm.LLVMBuildAtomicCmpXchg(l.builder, address, current, changed, .SequentiallyConsistent, .SequentiallyConsistent, 0)
	seen := llvm.LLVMBuildExtractValue(l.builder, exchange, 0, "")
	succeeded := llvm.LLVMBuildExtractValue(l.builder, exchange, 1, "")
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildSelect(l.builder, succeeded, changed, seen, ""), slot)
	llvm.LLVMBuildCondBr(l.builder, succeeded, done, loop)
	llvm.LLVMPositionBuilderAtEnd(l.builder, done)
	return llvm.LLVMBuildLoad2(l.builder, element, slot, "")
}

// llvm_atomic_increment builds ++ and -- on an _Atomic object, which is one
// atomic addition.
llvm_atomic_increment :: proc(l: ^Llvm, expression: UnaryExpr, type_id: TypeId) -> llvm.LLVMValueRef {
	address := llvm_address(l, expression.operand)
	adding := expression.op == .PreIncrement || expression.op == .PostIncrement
	one := llvm.LLVMConstInt(llvm_type(l, type_id), 1, 1)
	old := llvm.LLVMBuildAtomicRMW(l.builder, adding ? .Add : .Sub, address, one, .SequentiallyConsistent, 0)
	#partial switch expression.op {
	case .PostIncrement, .PostDecrement:
		return old
	}
	// A prefix increment is worth the value after the change, which is the one
	// that was written.
	return adding ? llvm.LLVMBuildAdd(l.builder, old, one, "") : llvm.LLVMBuildSub(l.builder, old, one, "")
}
