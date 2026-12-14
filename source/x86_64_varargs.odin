package main

// The three <stdarg.h> builtins in the x86-64 backend. The ABI (System V, x86-64)
// passes the first six integer arguments in registers and the first eight
// floating point ones in %xmm0 to %xmm7; a variadic function saves all of them in
// a block of its frame, and a va_list says how far into that block and into the
// stack the next argument is.

// X86_VARARG_SAVE is the size of the register save area: six integer registers of
// eight bytes and eight floating point ones of sixteen (3.5.7).
X86_VARARG_SAVE :: 176

// The distances into the save area where the floating point registers begin.
X86_VARARG_FLOAT_BASE :: 48

// x86_function_is_variadic says whether a function takes "..." arguments.
x86_function_is_variadic :: proc(f: ^X86, function: FunctionDef) -> bool {
	symbol := x86_symbol_of(f, function.declarator)
	if symbol == NO_SYMBOL {
		return false
	}
	types := &f.c.pool.types
	function_type := type_strip_atomic(types, f.c.sema.symbols[symbol].type)
	data, is_function := types_get(types, function_type).data.(FunctionType)
	return is_function && data.is_variadic
}

// x86_vararg_save writes the argument registers into the save area, which is the
// first thing a variadic function does with them: the body is free to use the
// registers afterwards.
x86_vararg_save :: proc(f: ^X86) {
	for register, index in X86_ARG_REGS {
		x86_emit(f, "movq %s, -%d(%%rbp)", register, f.vararg_save - u64(index * 8))
	}
	for register, index in X86_FLOAT_ARG_REGS {
		x86_emit(f, "movaps %s, -%d(%%rbp)", register, f.vararg_save - X86_VARARG_FLOAT_BASE - u64(index * 16))
	}
}

// x86_va_start fills the va_list of the function being emitted: where the next
// integer and floating point arguments are in the save area, where the arguments
// that did not fit in registers begin, and the save area itself.
x86_va_start :: proc(f: ^X86, data: VaStartExpr) {
	x86_expr(f, data.ap)
	x86_emit(f, "movl $%d, (%%rax)", f.named_integers * 8)
	x86_emit(f, "movl $%d, 4(%%rax)", X86_VARARG_FLOAT_BASE + f.named_floats * 16)
	x86_emit(f, "leaq 16(%%rbp), %%rcx")
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_emit(f, "leaq -%d(%%rbp), %%rcx", f.vararg_save)
	x86_emit(f, "movq %%rcx, 16(%%rax)")
}

// x86_va_end has nothing to do: the va_list is a value in the caller's frame and
// nothing is held open.
x86_va_end :: proc(f: ^X86, data: VaEndExpr) {
	_ = data
}

// x86_va_arg leaves the next argument where the caller of x86_expr expects the
// value of its type: in %rax, in %xmm0, or, for a long double, its address.
x86_va_arg :: proc(f: ^X86, node: NodeId, data: VaArgExpr) {
	types := &f.c.pool.types
	type_id := f.c.ast.nodes[node].type
	value := type_strip_atomic(types, type_id)
	_, is_record := types_get(types, value).data.(RecordType)
	if x86_is_complex(types, value) {
		// A complex value travels as the address of the object that holds it, so
		// reading one out of a va_list needs a place of its own, which is not built
		// yet (3.5.7).
		codegen_error(f.c, node, "va_arg of a complex value is not supported yet")
		return
	}
	x86_expr(f, data.ap)
	if is_record {
		x86_va_arg_aggregate(f, node, value)
		return
	}
	if x86_is_long_double(types, type_id) {
		// A long double is always handed over on the stack, sixteen byte aligned.
		x86_emit(f, "movq 8(%%rax), %%rdx")
		x86_emit(f, "addq $15, %%rdx")
		x86_emit(f, "andq $-16, %%rdx")
		x86_emit(f, "leaq 16(%%rdx), %%rcx")
		x86_emit(f, "movq %%rcx, 8(%%rax)")
		x86_emit(f, "movq %%rdx, %%rax")
		return
	}
	stack_label := codegen_label(f.c, "va_stack")
	done_label := codegen_label(f.c, "va_done")
	if x86_is_float(types, type_id) {
		x86_emit(f, "movl 4(%%rax), %%ecx")
		x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_SAVE)
		x86_emit(f, "jae %s", stack_label)
		x86_emit(f, "movq 16(%%rax), %%rdx")
		x86_emit(f, "addq %%rcx, %%rdx")
		x86_emit(f, "addl $16, 4(%%rax)")
		x86_emit(f, "jmp %s", done_label)
	} else {
		x86_emit(f, "movl (%%rax), %%ecx")
		x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_FLOAT_BASE)
		x86_emit(f, "jae %s", stack_label)
		x86_emit(f, "movq 16(%%rax), %%rdx")
		x86_emit(f, "addq %%rcx, %%rdx")
		x86_emit(f, "addl $8, (%%rax)")
		x86_emit(f, "jmp %s", done_label)
	}
	x86_label_line(f, stack_label)
	x86_emit(f, "movq 8(%%rax), %%rdx")
	x86_emit(f, "leaq 8(%%rdx), %%rcx")
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_label_line(f, done_label)
	// The value is where %rdx points: load it the way its type travels.
	if x86_is_float(types, type_id) {
		x86_emit(f, "movsd (%%rdx), %%xmm0")
		return
	}
	x86_emit(f, "movq %%rdx, %%rax")
	x86_load_typed(f, type_id)
}


// x86_va_arg_aggregate reads an aggregate out of the va_list in %rax and leaves its
// address in %rax, which is where the caller of x86_expr expects an aggregate. An
// aggregate of two eightbytes or less comes from the register save area while they
// are left there, and from the area on the stack after that; a bigger one is always
// on the stack (3.5.7).
x86_va_arg_aggregate :: proc(f: ^X86, node: NodeId, value: TypeId) {
	types := &f.c.pool.types
	size := int(type_size(types, value))
	rounded := int(align_up(u64(max(size, 1)), 8))
	switch va_arg_class(types, value) {
	case .Integer:
		x86_va_arg_integer_aggregate(f, rounded / 8, rounded)
	case .Sse:
		x86_va_arg_sse_aggregate(f, node, rounded / 8, rounded)
	case .Memory:
		x86_va_arg_memory_aggregate(f, rounded)
	}
}

// x86_va_arg_integer_aggregate reads an aggregate of integer eightbytes: the whole
// of it comes out of the integer registers while they have room for all of them,
// and out of the caller's area otherwise, where the eightbytes are next to each
// other and the value is already in the shape it is wanted in.
@(private = "file")
x86_va_arg_integer_aggregate :: proc(f: ^X86, eightbytes: int, rounded: int) {
	stack_label := codegen_label(f.c, "va_stack")
	done_label := codegen_label(f.c, "va_done")
	x86_emit(f, "movl (%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_FLOAT_BASE - 8 * eightbytes)
	x86_emit(f, "ja %s", stack_label)
	// And the other way round: a floating point argument that ran the SSE
	// registers out put everything after it on the stack too (3.5.7).
	x86_emit(f, "movl 4(%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_SAVE)
	x86_emit(f, "jae %s", stack_label)
	x86_emit(f, "movl (%%rax), %%ecx")
	x86_emit(f, "movq 16(%%rax), %%rdx")
	x86_emit(f, "addq %%rcx, %%rdx")
	x86_emit(f, "addl $%d, (%%rax)", 8 * eightbytes)
	x86_emit(f, "jmp %s", done_label)
	x86_label_line(f, stack_label)
	x86_emit(f, "movq 8(%%rax), %%rdx")
	x86_emit(f, "leaq %d(%%rdx), %%rcx", rounded)
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_label_line(f, done_label)
	x86_emit(f, "movq %%rdx, %%rax")
}

// x86_va_arg_sse_aggregate reads an aggregate of vector eightbytes. The save area
// keeps each SSE register in a slot of sixteen bytes, so the eightbytes of the
// aggregate are not next to each other there, while they are in the area on the
// stack: each one is copied into the slot the frame keeps for this read, and the
// address of that slot is the value.
@(private = "file")
x86_va_arg_sse_aggregate :: proc(f: ^X86, node: NodeId, eightbytes: int, rounded: int) {
	place := int(f.temp_slots[node])
	stack_label := codegen_label(f.c, "va_stack")
	done_label := codegen_label(f.c, "va_done")
	x86_emit(f, "movl 4(%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_SAVE - 16 * eightbytes)
	x86_emit(f, "ja %s", stack_label)
	// Once the integer registers ran out the caller stopped using registers
	// altogether, so everything after that is in the area on the stack, whatever
	// this class still has free (3.5.7).
	x86_emit(f, "movl (%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_FLOAT_BASE)
	x86_emit(f, "jae %s", stack_label)
	x86_emit(f, "movl 4(%%rax), %%ecx")
	x86_emit(f, "movq 16(%%rax), %%rdx")
	x86_emit(f, "addq %%rcx, %%rdx")
	x86_emit(f, "addl $%d, 4(%%rax)", 16 * eightbytes)
	x86_emit(f, "movq $16, %%r8")
	x86_emit(f, "jmp %s", done_label)
	x86_label_line(f, stack_label)
	x86_emit(f, "movq 8(%%rax), %%rdx")
	x86_emit(f, "leaq %d(%%rdx), %%rcx", rounded)
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_emit(f, "movq $8, %%r8")
	x86_label_line(f, done_label)
	for k in 0 ..< eightbytes {
		if k == 0 {
			x86_emit(f, "movsd (%%rdx), %%xmm0")
		} else {
			x86_emit(f, "imulq $%d, %%r8, %%rcx", k)
			x86_emit(f, "movsd (%%rdx,%%rcx), %%xmm0")
		}
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", place - k * 8)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", place)
}

// x86_va_arg_memory_aggregate reads an aggregate that is always in the caller's
// area: the pointer to it is the value, and it moves on by the size of the
// aggregate.
@(private = "file")
x86_va_arg_memory_aggregate :: proc(f: ^X86, rounded: int) {
	x86_emit(f, "movq 8(%%rax), %%rdx")
	x86_emit(f, "leaq %d(%%rdx), %%rcx", rounded)
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_emit(f, "movq %%rdx, %%rax")
}
