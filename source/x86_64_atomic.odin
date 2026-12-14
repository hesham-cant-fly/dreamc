package main

// Access to _Atomic objects (ISO/IEC 9899:2011 6.7.3, 7.17). An object that is
// atomic is read and written as one operation, so a compound assignment and ++
// or -- can not be a load followed by a store: the read and the write are one
// locked instruction, and when another thread got in between, the whole thing is
// tried again. A plain load or store of an aligned object of one slot is already
// a single move, which is all C asks of it.

// x86_is_atomic reports whether a type is an _Atomic object, which C writes two
// ways: the qualifier on the type, or _Atomic ( type-name ) as a type of its own.
x86_is_atomic :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	value := types_get(types, type_id)
	if _, is_atomic := value.data.(AtomicOf); is_atomic {
		return true
	}
	return .Atomic in value.qualifiers
}

// x86_atomic_load reads the object at the address in the register into %rax, at
// its own width and signedness.
x86_atomic_load :: proc(f: ^X86, type_id: TypeId, register: string) {
	types := &f.c.pool.types
	signed := x86_is_signed(types, type_id)
	switch type_size(types, type_id) {
	case 1:
		x86_emit(f, signed ? "movsbq (%%%s), %%rax" : "movzbq (%%%s), %%rax", register)
	case 2:
		x86_emit(f, signed ? "movswq (%%%s), %%rax" : "movzwq (%%%s), %%rax", register)
	case 4:
		x86_emit(f, signed ? "movslq (%%%s), %%rax" : "movl (%%%s), %%eax", register)
	case:
		x86_emit(f, "movq (%%%s), %%rax", register)
	}
}

// x86_atomic_cmpxchg stores %r10 into the object at the address in the register
// when the object still holds what %rax holds, and loads what it holds now into
// %rax when it does not, which is how the retry loop sees the change.
x86_atomic_cmpxchg :: proc(f: ^X86, type_id: TypeId, address: string) {
	switch type_size(&f.c.pool.types, type_id) {
	case 1:
		x86_emit(f, "lock cmpxchgb %%r10b, (%%%s)", address)
	case 2:
		x86_emit(f, "lock cmpxchgw %%r10w, (%%%s)", address)
	case 4:
		x86_emit(f, "lock cmpxchgl %%r10d, (%%%s)", address)
	case:
		x86_emit(f, "lock cmpxchgq %%r10, (%%%s)", address)
	}
}

// x86_atomic_compound writes "a += b" and its relatives on an _Atomic object:
// %r11 holds the address, %r8 the right side, and the combine in
// x86_compound_apply leaves the value to store in %rax.
x86_atomic_compound :: proc(f: ^X86, node: NodeId, expression: AssignExpr, type_id: TypeId) {
	x86_addr(f, expression.target)
	x86_emit(f, "movq %%rax, %%r11")
	x86_expr(f, expression.value)
	x86_emit(f, "movq %%rax, %%r8")
	x86_atomic_load(f, type_id, "r11")
	retry := codegen_label(f.c, "atomic")
	x86_label_line(f, retry)
	x86_emit(f, "movq %%rax, %%r9")
	x86_emit(f, "movq %%r8, %%rcx")
	x86_compound_apply(f, expression.op, type_id)
	x86_atomic_commit(f, type_id, retry)
	_ = node
}

// x86_atomic_commit tries to store the value in %rax, keeping %rax for the value
// the object is expected to hold, and goes back to retry when another thread got
// there first. The new value is in %rax at the end either way.
x86_atomic_commit :: proc(f: ^X86, type_id: TypeId, retry: string) {
	x86_emit(f, "movq %%rax, %%r10")
	x86_emit(f, "movq %%r9, %%rax")
	x86_atomic_cmpxchg(f, type_id, "r11")
	x86_emit(f, "jne %s", retry)
	x86_emit(f, "movq %%r10, %%rax")
	x86_convert(f, type_id, type_id)
}

// x86_atomic_inc_dec writes ++ and -- on an _Atomic object the same way, and
// gives back the new value for a prefix operator and the old one for a postfix.
x86_atomic_inc_dec :: proc(f: ^X86, node: NodeId, expression: UnaryExpr, type_id: TypeId) {
	x86_addr(f, expression.operand)
	x86_emit(f, "movq %%rax, %%r11")
	x86_atomic_load(f, type_id, "r11")
	retry := codegen_label(f.c, "atomic")
	x86_label_line(f, retry)
	x86_emit(f, "movq %%rax, %%r9")
	x86_emit(f, "addq $%d, %%rax", x86_atomic_step(expression.op))
	x86_atomic_commit(f, type_id, retry)
	if expression.op == .PostIncrement || expression.op == .PostDecrement {
		x86_emit(f, "movq %%r9, %%rax")
	}
	_ = node
}

// x86_atomic_step is how far ++ and -- move the object: one, or minus one.
x86_atomic_step :: proc(op: UnaryOp) -> int {
	if op == .PreDecrement || op == .PostDecrement {
		return -1
	}
	return 1
}
