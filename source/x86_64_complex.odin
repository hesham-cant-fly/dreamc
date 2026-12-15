package main

// Complex values in the backend (ISO/IEC 9899:2011 6.2.5, Annex G). A complex
// object is two reals side by side, so its value travels as the address of those
// two, the way a record does, and every operation here reads and writes the two
// halves in memory. A half is held as a double while it is computed, whatever
// its own type is, which is how this backend holds long double as well.

// x86_is_complex reports whether a type holds a complex value.
x86_is_complex :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, type_strip_atomic(types, type_id)).data.(ComplexType)
	return ok
}

// x86_complex_element is the type of one half of a complex value.
x86_complex_element :: proc(types: ^Types, type_id: TypeId) -> TypeId {
	switch type_size(types, type_strip_atomic(types, type_id)) {
	case 8:
		return TYPE_FLOAT
	case 16:
		return TYPE_DOUBLE
	case:
		return TYPE_LDOUBLE
	}
}

// x86_complex_half is the distance in bytes from one half of a complex value to
// the other, which is the size of one real of its kind.
x86_complex_half :: proc(types: ^Types, type_id: TypeId) -> int {
	return int(type_size(types, x86_complex_element(types, type_id)))
}

// x86_complex_load_half reads a half as a double, converting a float or a long
// double on the way, so that two halves of different widths can be compared or
// combined in one precision.
x86_complex_load_half :: proc(f: ^X86, base: string, half: int, offset: int, register: string) {
	if half == 4 {
		x86_emit(f, "movss %d(%s), %s", offset, base, register)
		x86_emit(f, "cvtss2sd %s, %s", register, register)
		return
	}
	if half == 16 {
		// An 80 bit half is loaded on the x87 stack and narrowed into the spare area
		// of the frame, which no call writes over.
		f.spare_used += 8
		slot := int(f.spare_start - f.spare_used + 8)
		x86_emit(f, "fldt %d(%s)", offset, base)
		x86_emit(f, "fstpl -%d(%%rbp)", slot)
		x86_emit(f, "movsd -%d(%%rbp), %s", slot, register)
		return
	}
	x86_emit(f, "movsd %d(%s), %s", offset, base, register)
}

// x86_complex_store_half writes a half back, narrowing to a float or widening to a
// long double if need be.
x86_complex_store_half :: proc(f: ^X86, register: string, base: string, half: int, offset: int) {
	if half == 4 {
		x86_emit(f, "cvtsd2ss %s, %s", register, register)
		x86_emit(f, "movss %s, %d(%s)", register, offset, base)
		return
	}
	if half == 16 {
		f.spare_used += 8
		slot := int(f.spare_start - f.spare_used + 8)
		x86_emit(f, "movsd %s, -%d(%%rbp)", register, slot)
		x86_emit(f, "fldl -%d(%%rbp)", slot)
		x86_emit(f, "fstpt %d(%s)", offset, base)
		return
	}
	x86_emit(f, "movsd %s, %d(%s)", register, offset, base)
}

// x86_copy_complex copies one complex value over another, both of them objects.
x86_copy_complex :: proc(f: ^X86, expression: AssignExpr) {
	size := type_size(&f.c.pool.types, f.c.ast.nodes[expression.target].type)
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_complex_address(f, expression.value, f.c.ast.nodes[expression.target].type)
	x86_emit(f, "movq %%rax, %%rsi")
	x86_emit(f, "popq %%rdi")
	x86_emit(f, "movq %%rdi, %%rax")
	x86_emit(f, "movq $%d, %%rcx", size)
	x86_emit(f, "rep movsb")
}

// x86_complex_address leaves the address of a value's two reals in %rax. A value
// that is a real number stands in for a complex one with a zero imaginary half,
// so its halves are built in the slot the frame layout gave it.
x86_complex_address :: proc(f: ^X86, value: NodeId, complex_type: TypeId) {
	types := &f.c.pool.types
	if x86_is_complex(types, f.c.ast.nodes[value].type) {
		x86_expr(f, value)
		return
	}
	offset := f.temp_slots[value]
	x86_expr_as_double(f, value)
	x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_complex_store_half(f, "%xmm0", "%rcx", x86_complex_half(types, complex_type), 0)
	x86_emit(f, "movq $0, %d(%%rcx)", x86_complex_half(types, complex_type))
	x86_emit(f, "movq %%rcx, %%rax")
}

// x86_complex_cast converts a real value into a complex one and back, which is
// the only conversion a complex value takes part in.
x86_complex_cast :: proc(f: ^X86, node, operand: NodeId, from, to: TypeId) {
	types := &f.c.pool.types
	switch {
	case x86_is_complex(types, to) && !x86_is_complex(types, from):
		x86_complex_from_real(f, node, operand, to)
	case x86_is_complex(types, from) && !x86_is_complex(types, to):
		x86_complex_to_real(f, operand, to)
	case:
		// Both are complex: the halves are already the common type unless the two
		// kinds differ, which is a conversion of each half (6.3.1.5).
		if x86_complex_half(types, from) == x86_complex_half(types, to) {
			x86_expr(f, operand)
			return
		}
		x86_complex_convert(f, node, operand, from, to)
	}
}

// x86_complex_temp is the frame offset of the sixteen bytes a complex conversion
// builds its result in. The layout gives a complex temporary a slot of its own; one
// the scan did not foresee, such as the value of an initializer or of a return,
// works in the spare area, which is inside the frame and so is not written over by
// a call.
x86_complex_temp :: proc(f: ^X86, node: NodeId) -> int {
	// A slot of the node's own is used only when it is room for sixteen bytes: the
	// result slot of a call that returns a float complex value holds eight.
	offset, known := f.temp_slots[node]
	if known && type_size(&f.c.pool.types, f.c.ast.nodes[node].type) >= 16 {
		return int(offset)
	}
	f.spare_used += 16
	return int(f.spare_start - f.spare_used + 16)
}

// x86_complex_convert builds a complex value of another kind in the node's own
// slot: each half is read as a double and written back as a half of the target
// kind, so a double is rounded to a float and a float is widened exactly.
x86_complex_convert :: proc(f: ^X86, node, value: NodeId, from, to: TypeId) {
	types := &f.c.pool.types
	source := x86_complex_half(types, from)
	target := x86_complex_half(types, to)
	offset := x86_complex_temp(f, node)
	x86_expr(f, value)
	x86_emit(f, "pushq %%rax")
	for half in 0 ..< 2 {
		x86_emit(f, "movq (%%rsp), %%rax")
		x86_complex_load_half(f, "%rax", source, half * source, "%xmm0")
		x86_emit(f, "leaq -%d(%%rbp), %%rcx", offset)
		x86_complex_store_half(f, "%xmm0", "%rcx", target, half * target)
	}
	x86_emit(f, "addq $8, %%rsp")
	x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
}

// x86_complex_from_real builds the value of a real number as a complex one: the
// number is the real half and the imaginary half is zero.
x86_complex_from_real :: proc(f: ^X86, node, operand: NodeId, to: TypeId) {
	types := &f.c.pool.types
	half := x86_complex_half(types, to)
	offset := x86_complex_temp(f, node)
	x86_expr_as_double(f, operand)
	x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_complex_store_half(f, "%xmm0", "%rcx", half, 0)
	// The imaginary half is zero, and only as wide as the half itself: a float
	// half is four bytes, so a quadword write would reach past the value.
	if half == 4 {
		x86_emit(f, "movl $0, 4(%%rcx)")
	} else {
		x86_emit(f, "movq $0, 8(%%rcx)")
	}
	x86_emit(f, "movq %%rcx, %%rax")
}

// x86_complex_to_real drops the imaginary half and converts the real one.
x86_complex_to_real :: proc(f: ^X86, operand: NodeId, to: TypeId) {
	types := &f.c.pool.types
	half := x86_complex_half(types, f.c.ast.nodes[operand].type)
	x86_expr(f, operand)
	x86_complex_load_half(f, "%rax", half, 0, "%xmm0")
	if !x86_is_float(types, to) {
		x86_double_to_int(f, to)
	}
}

// x86_complex_binary combines two complex values. Each side leaves the address
// of its two reals in %rax, and the result is built in the node's frame slot.
x86_complex_binary :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) {
	types := &f.c.pool.types
	// A comparison has the type int, so the kind of complex value being compared
	// comes from its sides, which the checker has brought to one type.
	type_id := x86_complex_operand_type(f, node, expression)
	if type_id == TYPE_NONE {
		type_id = f.c.ast.nodes[node].type
	}
	half := x86_complex_half(types, type_id)
	// Each side is read as the kind it holds, since the checker brings the sides to
	// one type without converting them (6.3.1.8).
	left_half := x86_complex_half_of(f, expression.left, half)
	right_half := x86_complex_half_of(f, expression.right, half)
	x86_complex_address(f, expression.left, type_id)
	x86_emit(f, "pushq %%rax")
	x86_complex_address(f, expression.right, type_id)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	#partial switch expression.op {
	case .Add:
		x86_complex_sum(f, node, left_half, right_half, half, "addsd")
	case .Sub:
		x86_complex_sum(f, node, left_half, right_half, half, "subsd")
	case .Mul:
		x86_complex_mul(f, node, left_half, right_half, half)
	case .Div:
		x86_complex_div(f, node, left_half, right_half, half)
	case .Equal, .NotEqual:
		x86_complex_equal(f, left_half, right_half, expression.op == .NotEqual)
	case:
		codegen_error(f.c, node, "this operator is not supported on a complex value")
	}
}

// x86_complex_operand_type is the complex type the two sides of an expression are
// brought to: the type of the expression itself, or, for a comparison, the type of
// the side that is complex.
x86_complex_operand_type :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) -> TypeId {
	types := &f.c.pool.types
	// The checker brings the two sides of an arithmetic operator to one type, and
	// that is the type of the expression itself. A comparison has the type int, so
	// there the kind comes from the side that is complex (6.3.1.8).
	if x86_is_complex(types, f.c.ast.nodes[node].type) {
		return f.c.ast.nodes[node].type
	}
	if x86_is_complex(types, f.c.ast.nodes[expression.left].type) {
		return f.c.ast.nodes[expression.left].type
	}
	if x86_is_complex(types, f.c.ast.nodes[expression.right].type) {
		return f.c.ast.nodes[expression.right].type
	}
	return TYPE_NONE
}

// x86_complex_half_of is the distance between the halves of one side of a complex
// expression: its own kind when the side is complex, and the kind of the
// expression when it is a real number standing in for one, which is built as the
// kind the expression asks for.
@(private = "file")
x86_complex_half_of :: proc(f: ^X86, value: NodeId, half: int) -> int {
	types := &f.c.pool.types
	if value != NULL_NODE && x86_is_complex(types, f.c.ast.nodes[value].type) {
		return x86_complex_half(types, f.c.ast.nodes[value].type)
	}
	return half
}

// x86_complex_sum adds or subtracts two complex values a half at a time.
x86_complex_sum :: proc(f: ^X86, node: NodeId, left_half, right_half, half: int, opcode: string) {
	offset := -int(f.temp_slots[node])
	for index in 0 ..< 2 {
		x86_complex_load_half(f, "%rax", left_half, index * left_half, "%xmm0")
		x86_complex_load_half(f, "%rcx", right_half, index * right_half, "%xmm1")
		x86_emit(f, "%s %%xmm1, %%xmm0", opcode)
		x86_complex_store_half(f, "%xmm0", "%rbp", half, offset + index * half)
	}
	x86_emit(f, "leaq %d(%%rbp), %%rax", offset)
}

// x86_complex_mul multiplies two complex values: the real half is
// a.re*b.re - a.im*b.im and the imaginary half a.re*b.im + a.im*b.re.
x86_complex_mul :: proc(f: ^X86, node: NodeId, left_half, right_half, half: int) {
	offset := -int(f.temp_slots[node])
	x86_complex_load_halves(f, left_half, right_half)
	x86_emit(f, "movsd %%xmm0, %%xmm4")
	x86_emit(f, "mulsd %%xmm2, %%xmm4")
	x86_emit(f, "movsd %%xmm1, %%xmm5")
	x86_emit(f, "mulsd %%xmm3, %%xmm5")
	x86_emit(f, "subsd %%xmm5, %%xmm4")
	x86_emit(f, "mulsd %%xmm3, %%xmm0")
	x86_emit(f, "mulsd %%xmm2, %%xmm1")
	x86_emit(f, "addsd %%xmm1, %%xmm0")
	x86_complex_store_halves(f, offset, half)
}

// x86_complex_div divides two complex values by the formulas of Annex G, with
// the squared modulus of the divisor as the denominator.
x86_complex_div :: proc(f: ^X86, node: NodeId, left_half, right_half, half: int) {
	offset := -int(f.temp_slots[node])
	x86_complex_load_halves(f, left_half, right_half)
	// xmm4 = b.re*b.re + b.im*b.im
	x86_emit(f, "movsd %%xmm2, %%xmm4")
	x86_emit(f, "mulsd %%xmm2, %%xmm4")
	x86_emit(f, "movsd %%xmm3, %%xmm5")
	x86_emit(f, "mulsd %%xmm3, %%xmm5")
	x86_emit(f, "addsd %%xmm5, %%xmm4")
	// xmm5 = (a.re*b.re + a.im*b.im) / denom
	x86_emit(f, "movsd %%xmm0, %%xmm5")
	x86_emit(f, "mulsd %%xmm2, %%xmm5")
	x86_emit(f, "movsd %%xmm1, %%xmm6")
	x86_emit(f, "mulsd %%xmm3, %%xmm6")
	x86_emit(f, "addsd %%xmm6, %%xmm5")
	x86_emit(f, "divsd %%xmm4, %%xmm5")
	// xmm1 = (a.im*b.re - a.re*b.im) / denom
	x86_emit(f, "mulsd %%xmm2, %%xmm1")
	x86_emit(f, "mulsd %%xmm3, %%xmm0")
	x86_emit(f, "subsd %%xmm0, %%xmm1")
	x86_emit(f, "divsd %%xmm4, %%xmm1")
	// The halves of a product and of a quotient are stored from xmm4 and xmm0.
	x86_emit(f, "movsd %%xmm5, %%xmm4")
	x86_emit(f, "movsd %%xmm1, %%xmm0")
	x86_complex_store_halves(f, offset, half)
}

// x86_complex_load_halves reads a into xmm0/xmm1 and b into xmm2/xmm3, with the
// addresses the caller left in %rax and %rcx.
x86_complex_load_halves :: proc(f: ^X86, left_half, right_half: int) {
	x86_complex_load_half(f, "%rax", left_half, 0, "%xmm0")
	x86_complex_load_half(f, "%rax", left_half, left_half, "%xmm1")
	x86_complex_load_half(f, "%rcx", right_half, 0, "%xmm2")
	x86_complex_load_half(f, "%rcx", right_half, right_half, "%xmm3")
}

// x86_complex_store_halves writes the result of a multiplication or a division,
// in xmm4 for the real half and xmm0 for the imaginary one, into the node's slot,
// and leaves its address in %rax.
x86_complex_store_halves :: proc(f: ^X86, offset: int, half: int) {
	x86_complex_store_half(f, "%xmm4", "%rbp", half, offset)
	x86_complex_store_half(f, "%xmm0", "%rbp", half, offset + half)
	x86_emit(f, "leaq %d(%%rbp), %%rax", offset)
}

// x86_complex_equal compares two complex values half by half; a NaN makes them
// unequal, as it does for a real. Each side is read as the kind it holds, so a float
// half widens into the double the comparison is made in (6.5.9p4).
x86_complex_equal :: proc(f: ^X86, left_half, right_half: int, different: bool) {
	x86_emit(f, "xorq %%r10, %%r10")
	for index in 0 ..< 2 {
		x86_complex_load_half(f, "%rax", left_half, index * left_half, "%xmm0")
		x86_complex_load_half(f, "%rcx", right_half, index * right_half, "%xmm1")
		x86_emit(f, "ucomisd %%xmm1, %%xmm0")
		x86_emit(f, "setne %%r8b")
		x86_emit(f, "setp %%r9b")
		x86_emit(f, "orb %%r9b, %%r8b")
		x86_emit(f, "orb %%r8b, %%r10b")
	}
	x86_emit(f, "movzbq %%r10b, %%rax")
	if !different {
		x86_emit(f, "xorq $1, %%rax")
	}
}

// x86_complex_test is the truth value of a complex value: false only when both
// halves are zero.
x86_complex_test :: proc(f: ^X86, node: NodeId) {
	half := x86_complex_half(&f.c.pool.types, f.c.ast.nodes[node].type)
	x86_expr(f, node)
	x86_complex_load_half(f, "%rax", half, 0, "%xmm0")
	x86_complex_load_half(f, "%rax", half, half, "%xmm1")
	x86_emit(f, "orpd %%xmm1, %%xmm0")
	x86_emit(f, "xorpd %%xmm1, %%xmm1")
	x86_emit(f, "ucomisd %%xmm1, %%xmm0")
	x86_emit(f, "setne %%al")
	x86_emit(f, "setp %%cl")
	x86_emit(f, "orb %%cl, %%al")
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_complex_compound writes "a += b" and its relatives: the operation is done
// into the node's slot and the result copied back over the target.
x86_complex_compound :: proc(f: ^X86, node: NodeId, expression: AssignExpr, type_id: TypeId) {
	half := x86_complex_half(&f.c.pool.types, type_id)
	value_half := x86_complex_half_of(f, expression.value, half)
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_complex_address(f, expression.value, type_id)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	#partial switch expression.op {
	case .AddAssign:
		x86_complex_sum(f, node, half, value_half, half, "addsd")
	case .SubAssign:
		x86_complex_sum(f, node, half, value_half, half, "subsd")
	case .MulAssign:
		x86_complex_mul(f, node, half, value_half, half)
	case .DivAssign:
		x86_complex_div(f, node, half, value_half, half)
	case:
		codegen_error(f.c, node, "this compound assignment is not supported on a complex value")
	}
	x86_emit(f, "movq %%rax, %%rsi")
	x86_addr(f, expression.target)
	x86_emit(f, "movq %%rax, %%rdi")
	x86_emit(f, "movq $%d, %%rcx", type_size(&f.c.pool.types, type_id))
	x86_emit(f, "rep movsb")
}

// x86_complex_negate flips the sign bit of both halves, which keeps the sign of
// a zero as C asks.
x86_complex_negate :: proc(f: ^X86, node: NodeId, operand: NodeId) {
	half := x86_complex_half(&f.c.pool.types, f.c.ast.nodes[node].type)
	offset := -int(f.temp_slots[node])
	x86_expr(f, operand)
	x86_emit(f, "movq $-9223372036854775808, %%r11")
	x86_emit(f, "movq %%r11, %%xmm2")
	for index in 0 ..< 2 {
		x86_complex_load_half(f, "%rax", half, index * half, "%xmm0")
		x86_emit(f, "xorpd %%xmm2, %%xmm0")
		x86_complex_store_half(f, "%xmm0", "%rbp", half, offset + index * half)
	}
	x86_emit(f, "leaq %d(%%rbp), %%rax", offset)
}
