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
	if is_record || x86_is_complex(types, value) {
		// An aggregate argument is spread over registers and the stack by rules of
		// its own (3.5.7), which this does not read yet.
		codegen_error(f.c, node, "va_arg of an aggregate is not supported yet")
		return
	}
	x86_expr(f, data.ap)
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
