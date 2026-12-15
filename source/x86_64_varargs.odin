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
// address in %rax, which is where the caller of x86_expr expects an aggregate. Each
// eightbyte comes from the register of its own class while that class has a register
// left, and from the area on the stack after that; an aggregate of more than two
// eightbytes is always in that area (3.5.7). The eightbytes are copied into the slot
// the frame keeps for this read, since the save area keeps a vector register sixteen
// bytes from the next one and the value has to be in one place.
x86_va_arg_aggregate :: proc(f: ^X86, node: NodeId, value: TypeId) {
	types := &f.c.pool.types
	size := int(type_size(types, value))
	rounded := int(align_up(u64(max(size, 1)), 8))
	place := int(f.temp_slots[node])
	floating: [2]bool
	count := va_arg_eightbytes(types, value, &floating)
	if count < 0 {
		x86_va_arg_memory_aggregate(f, place, size, rounded)
		return
	}
	gp_bytes, sse_bytes := va_arg_class_bytes(count, floating)
	stack_label := codegen_label(f.c, "va_stack")
	done_label := codegen_label(f.c, "va_done")
	x86_emit(f, "movl (%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_FLOAT_BASE - gp_bytes)
	x86_emit(f, "ja %s", stack_label)
	x86_emit(f, "movl 4(%%rax), %%ecx")
	x86_emit(f, "cmpl $%d, %%ecx", X86_VARARG_SAVE - sse_bytes)
	x86_emit(f, "ja %s", stack_label)
	// It is in the registers: each eightbyte from the area of its own class.
	x86_emit(f, "movq 16(%%rax), %%r10")
	x86_emit(f, "movl (%%rax), %%ecx")
	x86_emit(f, "movl 4(%%rax), %%edx")
	x86_emit(f, "leaq -%d(%%rbp), %%r11", place)
	gp_index, sse_index := 0, 0
	for k in 0 ..< count {
		if floating[k] {
			x86_emit(f, "movq %d(%%r10,%%rdx), %%r8", 16 * sse_index)
			sse_index += 1
		} else {
			x86_emit(f, "movq %d(%%r10,%%rcx), %%r8", 8 * gp_index)
			gp_index += 1
		}
		x86_emit(f, "movq %%r8, %d(%%r11)", 8 * k)
	}
	x86_emit(f, "addl $%d, (%%rax)", gp_bytes)
	x86_emit(f, "addl $%d, 4(%%rax)", sse_bytes)
	x86_emit(f, "movq %%r11, %%rax")
	x86_emit(f, "jmp %s", done_label)
	x86_label_line(f, stack_label)
	x86_va_arg_memory_aggregate(f, place, size, rounded)
	x86_label_line(f, done_label)
}

// x86_va_arg_memory_aggregate copies an aggregate out of the area on the stack into
// the slot the frame keeps for it, and moves the pointer past it. It leaves the
// address of the slot in %rax.
@(private = "file")
x86_va_arg_memory_aggregate :: proc(f: ^X86, place: int, size: int, rounded: int) {
	x86_emit(f, "movq 8(%%rax), %%rsi")
	x86_emit(f, "leaq -%d(%%rbp), %%rdi", place)
	x86_emit(f, "movq $%d, %%rcx", size)
	x86_emit(f, "rep movsb")
	x86_emit(f, "movq 8(%%rax), %%rdx")
	x86_emit(f, "leaq %d(%%rdx), %%rcx", rounded)
	x86_emit(f, "movq %%rcx, 8(%%rax)")
	x86_emit(f, "leaq -%d(%%rbp), %%rax", place)
}
