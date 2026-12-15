package main

import "core:fmt"

// long double in the x86-64 backend, which is the one floating point type that
// does not live in a register of its own here.
//
// A long double is 80 bits wide, so it travels as the address of the object that
// holds it, the way a struct does: an expression of that type leaves the address
// of its value in %rax, and every operation loads its operands out of memory into
// the x87 stack, works on them there, and stores the result back into a slot of
// the frame. That is what keeps the extra precision: the arithmetic is done in 80
// bits rather than being rounded to a double first.
//
// The slots come from the frame layout, one per expression that needs one, so
// that nothing is put on the stack once the prologue has been written.

// x86_is_long_double reports whether a type is a long double.
x86_is_long_double :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	data, ok := types_get(types, type_strip_atomic(types, type_id)).data.(FloatType)
	return ok && data.kind == .LongDouble
}

// x86_reserve_operand gives an expression that is used where a long double is
// wanted a slot of its own, so that it can be widened into it.
x86_reserve_operand :: proc(f: ^X86, node: NodeId) {
	if node == NULL_NODE {
		return
	}
	if x86_is_long_double(&f.c.pool.types, f.c.ast.nodes[node].type) {
		return
	}
	x86_reserve_temp(f, node, 16)
}

// x86_long_double_operand leaves the address of a long double value in %rax,
// widening the value into its slot when it is of another type.
x86_long_double_operand :: proc(f: ^X86, node: NodeId) {
	if x86_is_long_double(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_long_double_expr(f, node)
		return
	}
	slot := x86_long_double_slot(f, node)
	// A complex value is its real half: the imaginary one is dropped (6.3.1.7).
	if x86_is_complex(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_expr(f, node)
		x86_complex_load_half(f, "%rax", x86_complex_half(&f.c.pool.types, f.c.ast.nodes[node].type), 0, "%xmm0")
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", slot)
		x86_emit(f, "fldl -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
		x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
		return
	}
	if x86_is_float(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_expr_as_double(f, node)
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", slot)
		x86_emit(f, "fldl -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	} else {
		x86_expr(f, node)
		x86_long_double_from_integer(f, f.c.ast.nodes[node].type, slot)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_from_integer turns the integer in %rax into a long double in the
// slot. fildq reads the register as a signed number, so an unsigned long long at or
// above 2^63 is halved, loaded and doubled, which is exact to the last bit
// (6.3.1.4p2).
x86_long_double_from_integer :: proc(f: ^X86, type_id: TypeId, slot: u64) {
	types := &f.c.pool.types
	if x86_is_signed(types, type_id) || type_size(types, type_id) < 8 {
		x86_emit(f, "movq %%rax, -%d(%%rbp)", slot)
		x86_emit(f, "fildq -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
		return
	}
	small := codegen_label(f.c, "ld_u64_small")
	done := codegen_label(f.c, "ld_u64_done")
	x86_emit(f, "pushq %%rcx")
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jns %s", small)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "andl $1, %%eax")
	x86_emit(f, "shrq $1, %%rcx")
	x86_emit(f, "orq %%rax, %%rcx")
	x86_emit(f, "movq %%rcx, -%d(%%rbp)", slot)
	x86_emit(f, "fildq -%d(%%rbp)", slot)
	x86_emit(f, "fadd %%st(0), %%st(0)")
	x86_emit(f, "jmp %s", done)
	x86_label_line(f, small)
	x86_emit(f, "movq %%rax, -%d(%%rbp)", slot)
	x86_emit(f, "fildq -%d(%%rbp)", slot)
	x86_label_line(f, done)
	x86_emit(f, "fstpt -%d(%%rbp)", slot)
	x86_emit(f, "popq %%rcx")
}

// x86_long_double_slot is the frame slot an expression of type long double works
// in. It was reserved while the frame was laid out.
x86_long_double_slot :: proc(f: ^X86, node: NodeId) -> u64 {
	// A slot of the node's own is used only when it is room for sixteen bytes: the
	// result slot of a call that returns a float complex value holds eight.
	if slot, ok := f.temp_slots[node]; ok && type_size(&f.c.pool.types, f.c.ast.nodes[node].type) >= 16 {
		return slot
	}
	// A value that the layout did not give a slot to works in the spare area, which
	// is inside the frame and so is not written over by a call.
	f.spare_used += 16
	return f.spare_start - f.spare_used + 16
}

// x86_long_double_expr writes the code of an expression whose value is a long
// double, and leaves the address of that value in %rax.
x86_long_double_expr :: proc(f: ^X86, node: NodeId) {
	#partial switch data in f.c.ast.nodes[node].data {
	case IdentExpr, IndexExpr, MemberExpr, CompoundLiteral:
		x86_addr(f, node)
	case ParenExpr:
		x86_long_double_expr(f, data.inner)
	case UnaryExpr:
		x86_long_double_unary(f, node, data)
	case CastExpr:
		x86_long_double_cast(f, node, data.operand, f.c.ast.nodes[data.operand].type, f.c.ast.nodes[node].type)
	case BinaryExpr:
		x86_long_double_binary(f, node, data)
	case AssignExpr:
		// An assignment to a long double leaves the address of its target in %rax
		// already, which is where the value of the expression is.
		x86_assign(f, node, data)
	case CondExpr:
		x86_long_double_conditional(f, data)
	case CommaExpr:
		for item in ast_list(f.c.ast, data.exprs) {
			x86_expr(f, item)
		}
	case CallExpr:
		x86_call(f, node, data)
	case VaArgExpr:
		x86_va_arg(f, node, data)
	case GenericExpr:
		for association in ast_list(f.c.ast, data.associations) {
			assoc := f.c.ast.nodes[association].data.(GenericAssoc)
			if f.c.ast.nodes[assoc.value].type != TYPE_NONE {
				x86_long_double_expr(f, assoc.value)
				return
			}
		}
	case IntLiteral, CharLiteral, FloatLiteral:
		x86_long_double_literal(f, node)
	case:
		codegen_error(f.c, node, "this expression is not supported as a long double")
		x86_emit(f, "xorq %%rax, %%rax")
	}
}

// x86_long_double_literal builds the value of a constant in its slot.
x86_long_double_literal :: proc(f: ^X86, node: NodeId) {
	slot := x86_long_double_slot(f, node)
	#partial switch data in f.c.ast.nodes[node].data {
	case FloatLiteral:
		value, ok := number_parse_float(data.text)
		if !ok {
			codegen_error(f.c, node, "cannot read the floating point constant %s", data.text)
			value = 0
		}
		// The constant is written out as a double and widened, so its digits are
		// those of a double: a literal with more of them is read that way.
		label := codegen_float_label(f.c, value)
		x86_emit(f, "movsd %s(%%rip), %%xmm0", label)
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", slot)
		x86_emit(f, "fldl -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	case IntLiteral:
		x86_emit(f, "movq $%d, %%rax", i64(data.value))
		x86_emit(f, "movq %%rax, -%d(%%rbp)", slot)
		x86_emit(f, "fildq -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	case CharLiteral:
		x86_emit(f, "movq $%d, %%rax", data.value)
		x86_emit(f, "movq %%rax, -%d(%%rbp)", slot)
		x86_emit(f, "fildq -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_unary writes a unary operator on a long double.
x86_long_double_unary :: proc(f: ^X86, node: NodeId, expression: UnaryExpr) {
	#partial switch expression.op {
	case .Plus:
		x86_long_double_expr(f, expression.operand)
	case .Minus:
		x86_long_double_expr(f, expression.operand)
		slot := x86_long_double_slot(f, node)
		x86_emit(f, "fldt (%%rax)")
		x86_emit(f, "fchs")
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
		x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
	case .Deref:
		x86_expr(f, expression.operand)
	case .PreIncrement, .PostIncrement, .PreDecrement, .PostDecrement:
		x86_long_double_step(f, node, expression)
	case:
		codegen_error(f.c, node, "this operator is not supported on a long double")
	}
}

// x86_long_double_step adds one to a long double object, or takes one away, and
// leaves the value it had or the value it has now (6.5.2.4, 6.5.3.1). The step
// is the x87 constant one, and the result is written back as sixteen bytes.
@(private = "file")
x86_long_double_step :: proc(f: ^X86, node: NodeId, expression: UnaryExpr) {
	postfix := expression.op == .PostIncrement || expression.op == .PostDecrement
	increment := expression.op == .PreIncrement || expression.op == .PostIncrement
	slot := x86_long_double_slot(f, node)
	x86_addr(f, expression.operand)
	x86_emit(f, "movq %%rax, %%rcx")
	if postfix {
		// What a postfix operator is worth is the value the object had.
		x86_emit(f, "fldt (%%rcx)")
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	}
	x86_emit(f, "fldt (%%rcx)")
	x86_emit(f, "fld1")
	if increment {
		x86_emit(f, "faddp %%st, %%st(1)")
	} else {
		x86_emit(f, "fsubrp %%st, %%st(1)")
	}
	if postfix {
		// The new value goes into the object, and the old one stays the value.
		x86_emit(f, "fstpt (%%rcx)")
	} else {
		x86_emit(f, "fld %%st(0)")
		x86_emit(f, "fstpt (%%rcx)")
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_binary writes an arithmetic operation on two long doubles, or a
// comparison when the operator is one: the operands are loaded into the x87 stack
// and the instruction works on them there.
x86_long_double_binary :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) {
	#partial switch expression.op {
	case .Less, .Greater, .LessEqual, .GreaterEqual, .Equal, .NotEqual:
		x86_long_double_compare(f, node, expression)
		return
	}
	slot := x86_long_double_slot(f, node)
	x86_long_double_operands(f, expression)
	#partial switch expression.op {
	case .Add:
		x86_emit(f, "faddp %%st, %%st(1)")
	case .Sub:
		x86_emit(f, "fsubrp %%st, %%st(1)")
	case .Mul:
		x86_emit(f, "fmulp %%st, %%st(1)")
	case .Div:
		x86_emit(f, "fdivrp %%st, %%st(1)")
	case:
		codegen_error(f.c, node, "this operator does not take long double operands")
	}
	x86_emit(f, "fstpt -%d(%%rbp)", slot)
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_operands loads the two sides of an operation into the x87
// stack, the left one under the right one, so that an instruction that combines
// them computes left op right.
x86_long_double_operands :: proc(f: ^X86, expression: BinaryExpr) {
	x86_long_double_operand(f, expression.left)
	x86_emit(f, "pushq %%rax")
	x86_long_double_operand(f, expression.right)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	x86_emit(f, "fldt (%%rax)")
	x86_emit(f, "fldt (%%rcx)")
}

// x86_long_double_compare compares two long doubles and leaves 1 or 0 in %rax,
// with a NaN making every ordered comparison false, as C asks.
x86_long_double_compare :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) {
	_ = node
	x86_long_double_operand(f, expression.left)
	x86_emit(f, "pushq %%rax")
	x86_long_double_operand(f, expression.right)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	// The right side is loaded first, so that the comparison instruction, which
	// compares the top of the stack with the one under it, compares left with right.
	x86_emit(f, "fldt (%%rcx)")
	x86_emit(f, "fldt (%%rax)")
	x86_emit(f, "fucomip %%st(1), %%st")
	x86_emit(f, "fstp %%st(0)")
	#partial switch expression.op {
	case .Equal:
		x86_emit(f, "sete %%al")
		x86_emit(f, "setnp %%cl")
		x86_emit(f, "andb %%cl, %%al")
	case .NotEqual:
		x86_emit(f, "setne %%al")
		x86_emit(f, "setp %%cl")
		x86_emit(f, "orb %%cl, %%al")
	case .Less:
		x86_emit(f, "setb %%al")
	case .Greater:
		x86_emit(f, "seta %%al")
	case .LessEqual:
		x86_emit(f, "setbe %%al")
	case .GreaterEqual:
		x86_emit(f, "setae %%al")
	}
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_long_double_cast converts a value to a long double, or a long double to
// something else, through the x87 stack.
x86_long_double_cast :: proc(f: ^X86, node: NodeId, operand: NodeId, from, to: TypeId) {
	types := &f.c.pool.types
	slot := x86_long_double_slot(f, node)
	if !x86_is_long_double(types, to) {
		// A long double becoming an integer or a narrower floating point type.
		x86_long_double_expr(f, operand)
		x86_long_double_to_xmm(f, to)
		if x86_is_float(types, to) {
			return
		}
		x86_double_to_int(f, to)
		return
	}
	if x86_is_long_double(types, from) {
		x86_long_double_expr(f, operand)
		return
	}
	// A complex value becoming a long double is its real half (6.3.1.7).
	if x86_is_complex(types, from) {
		x86_long_double_operand(f, operand)
		return
	}
	// An integer or a narrower floating point value becoming a long double.
	if x86_is_float(types, from) {
		x86_expr_as_double(f, operand)
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", slot)
		x86_emit(f, "fldl -%d(%%rbp)", slot)
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
	} else {
		x86_expr(f, operand)
		x86_long_double_from_integer(f, from, slot)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_to_xmm loads the long double at the address in %rax into %xmm0
// as a double, narrowing it.
x86_long_double_to_xmm :: proc(f: ^X86, to: TypeId) {
	x86_emit(f, "fldt (%%rax)")
	x86_emit(f, "subq $16, %%rsp")
	x86_emit(f, "fstpl (%%rsp)")
	x86_emit(f, "movsd (%%rsp), %%xmm0")
	x86_emit(f, "addq $16, %%rsp")
	_ = to
}

// x86_long_double_conditional writes "a ? b : c" where both sides are long
// doubles: both write their value to the same slot.
x86_long_double_conditional :: proc(f: ^X86, expression: CondExpr) {
	slot := x86_long_double_slot(f, expression.then_expr)
	short := codegen_label(f.c, "ld_then")
	done := codegen_label(f.c, "ld_end")
	x86_condition(f, expression.cond)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jnz %s", short)
	// A side of another type is converted to a long double first (6.5.15p5).
	x86_long_double_operand(f, expression.else_expr)
	x86_long_double_copy(f, slot)
	x86_emit(f, "jmp %s", done)
	x86_label_line(f, short)
	x86_long_double_operand(f, expression.then_expr)
	x86_long_double_copy(f, slot)
	x86_label_line(f, done)
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_long_double_copy copies the sixteen bytes of a long double at the address
// in %rax into a slot of the frame.
x86_long_double_copy :: proc(f: ^X86, slot: u64) {
	x86_emit(f, "movq (%%rax), %%rcx")
	x86_emit(f, "movq %%rcx, -%d(%%rbp)", slot)
	x86_emit(f, "movq 8(%%rax), %%rcx")
	x86_emit(f, "movq %%rcx, -%d(%%rbp)", slot - 8)
}

// x86_long_double_store writes the long double at the address in %rax into the
// object at the address in %rcx.
x86_long_double_store :: proc(f: ^X86) {
	x86_emit(f, "movq (%%rax), %%r10")
	x86_emit(f, "movq %%r10, (%%rcx)")
	x86_emit(f, "movq 8(%%rax), %%r10")
	x86_emit(f, "movq %%r10, 8(%%rcx)")
}

// x86_long_double_test is what a condition does with a long double: it is true
// when it is not zero, and a NaN is true as well.
x86_long_double_test :: proc(f: ^X86, node: NodeId) {
	x86_long_double_expr(f, node)
	x86_emit(f, "fldt (%%rax)")
	x86_emit(f, "fldz")
	x86_emit(f, "fucomip %%st(1), %%st")
	x86_emit(f, "fstp %%st(0)")
	x86_emit(f, "setne %%al")
	x86_emit(f, "setp %%cl")
	x86_emit(f, "orb %%cl, %%al")
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_long_double_compound writes "a += b" and its relatives on a long double.
x86_long_double_compound :: proc(f: ^X86, expression: AssignExpr, type_id: TypeId) {
	_ = type_id
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_long_double_operand(f, expression.value)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	// %rax is the object, %rcx the right side.
	x86_emit(f, "fldt (%%rax)")
	x86_emit(f, "fldt (%%rcx)")
	#partial switch expression.op {
	case .AddAssign:
		x86_emit(f, "faddp %%st, %%st(1)")
	case .SubAssign:
		x86_emit(f, "fsubrp %%st, %%st(1)")
	case .MulAssign:
		x86_emit(f, "fmulp %%st, %%st(1)")
	case .DivAssign:
		x86_emit(f, "fdivrp %%st, %%st(1)")
	case:
		codegen_error(f.c, expression.target, "this operator does not take long double operands")
	}
	x86_emit(f, "fstpt (%%rax)")
}
