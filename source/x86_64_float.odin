package main

import "core:fmt"
import "core:strconv"
import "core:math"
import "core:strings"

// Floating point in the x86-64 backend.
//
// Every floating point value is held in %xmm0 as a double. A float is widened
// when it is loaded and narrowed when it is stored, which keeps one code path
// for both and is what the C rules say happens to the value of a float
// expression anyway. Integer values are converted with cvtsi2sd, and a double
// becomes an integer with cvttsd2si, which truncates toward zero as C asks.
//
// Arithmetic is addsd, subsd, mulsd and divsd. Comparisons use ucomisd and set
// the flags from the reversed operand order, which makes an unordered
// comparison (a NaN) come out false, as C requires; equality tests the parity
// flag as well.

// x86_is_float reports whether a type holds a floating point value.
x86_is_float :: proc(types: ^Types, type_id: TypeId) -> bool {
	return type_is_floating(types, type_strip_atomic(types, type_id))
}

// x86_expr_as_double writes the code of an expression and leaves its value in
// %xmm0 as a double, converting an integer when the expression has one.
x86_expr_as_double :: proc(f: ^X86, node: NodeId) {
	type_id := f.c.ast.nodes[node].type
	// A complex value is a double when only its real half is wanted.
	if x86_is_complex(&f.c.pool.types, type_id) {
		x86_complex_to_real(f, node, TYPE_DOUBLE)
		return
	}
	if x86_is_long_double(&f.c.pool.types, type_id) {
		// An 80 bit value is narrowed to a double when only that is wanted.
		x86_long_double_expr(f, node)
		x86_long_double_to_xmm(f, TYPE_DOUBLE)
		return
	}
	x86_expr(f, node)
	if !x86_is_float(&f.c.pool.types, type_id) {
		x86_int_to_double(f, type_id)
	}
}

// x86_int_to_double converts the integer in %rax to a double in %xmm0.
x86_int_to_double :: proc(f: ^X86, type_id: TypeId) {
	// cvtsi2sdq reads the whole 64 bit register as a signed number, and an unsigned
	// int reaches it sign-extended from 32 bits, so (unsigned int)-6 would convert
	// as -6 instead of 4294967290 (6.3.1.4p1). Clearing the top half first makes
	// the register hold the unsigned value.
	if !x86_is_signed(&f.c.pool.types, type_id) && type_size(&f.c.pool.types, type_id) == 4 {
		x86_emit(f, "movl %%eax, %%eax")
	}
	if !x86_is_signed(&f.c.pool.types, type_id) && type_size(&f.c.pool.types, type_id) == 8 {
		// cvtsi2sd takes a signed 64 bit integer, so an unsigned long long above
		// 2^63 would convert as a negative number. Halving it first brings it
		// under 2^63, and the halved value doubled is the original, so the answer
		// is exact to the last bit (6.3.1.4p2).
		small := codegen_label(f.c, "u64_small")
		done := codegen_label(f.c, "u64_done")
		x86_emit(f, "pushq %%rcx")
		x86_emit(f, "testq %%rax, %%rax")
		x86_emit(f, "jns %s", small)
		x86_emit(f, "movq %%rax, %%rcx")
		x86_emit(f, "andl $1, %%eax")
		x86_emit(f, "shrq $1, %%rcx")
		x86_emit(f, "orq %%rax, %%rcx")
		x86_emit(f, "cvtsi2sdq %%rcx, %%xmm0")
		x86_emit(f, "addsd %%xmm0, %%xmm0")
		x86_emit(f, "jmp %s", done)
		x86_label_line(f, small)
		x86_emit(f, "cvtsi2sdq %%rax, %%xmm0")
		x86_label_line(f, done)
		x86_emit(f, "popq %%rcx")
		return
	}
	x86_emit(f, "cvtsi2sdq %%rax, %%xmm0")
}

// x86_double_to_int converts the double in %xmm0 to an integer in %rax, of the
// width and signedness of the type.
// x86_double_to_bool turns the value in xmm0 into 0 or 1 by comparing it with
// zero (6.3.1.2). A not-a-number compares unordered, which is not equal to zero,
// so it is true.
x86_double_to_bool :: proc(f: ^X86) {
	x86_emit(f, "xorpd %%xmm1, %%xmm1")
	x86_emit(f, "ucomisd %%xmm1, %%xmm0")
	x86_emit(f, "setne %%al")
	x86_emit(f, "setp %%dl")
	x86_emit(f, "orb %%dl, %%al")
	x86_emit(f, "movzbl %%al, %%eax")
}

x86_double_to_int :: proc(f: ^X86, type_id: TypeId) {
	x86_emit(f, "cvttsd2siq %%xmm0, %%rax")
	x86_convert(f, TYPE_LONG, type_id)
}

// x86_push_double saves %xmm0 on the stack.
x86_push_double :: proc(f: ^X86) {
	x86_emit(f, "subq $8, %%rsp")
	x86_emit(f, "movsd %%xmm0, (%%rsp)")
}

// x86_pop_double restores %xmm1 from the stack.
x86_pop_double :: proc(f: ^X86) {
	x86_emit(f, "movsd (%%rsp), %%xmm1")
	x86_emit(f, "addq $8, %%rsp")
}

// x86_load_float reads the floating point object at the address in %rax into
// %xmm0 as a double.
x86_load_float :: proc(f: ^X86, type_id: TypeId) {
	if type_size(&f.c.pool.types, type_id) == 4 {
		x86_emit(f, "movss (%%rax), %%xmm0")
		x86_emit(f, "cvtss2sd %%xmm0, %%xmm0")
		return
	}
	x86_emit(f, "movsd (%%rax), %%xmm0")
}

// x86_store_float writes %xmm0 to the object at the address in %rcx.
x86_store_float :: proc(f: ^X86, type_id: TypeId) {
	if type_size(&f.c.pool.types, type_id) == 4 {
		x86_emit(f, "cvtsd2ss %%xmm0, %%xmm1")
		x86_emit(f, "movss %%xmm1, (%%rcx)")
		return
	}
	x86_emit(f, "movsd %%xmm0, (%%rcx)")
}

// x86_load_float_local reads the floating point local in its slot.
x86_load_float_local :: proc(f: ^X86, type_id: TypeId, symbol: SymbolId) {
	at := x86_local_operand(f, symbol, "%r10")
	if type_size(&f.c.pool.types, type_id) == 4 {
		x86_emit(f, "movss %s, %%xmm0", at)
		x86_emit(f, "cvtss2sd %%xmm0, %%xmm0")
		return
	}
	x86_emit(f, "movsd %s, %%xmm0", at)
}

// x86_store_float_local writes %xmm0 to the slot of a local.
x86_store_float_local :: proc(f: ^X86, type_id: TypeId, symbol: SymbolId) {
	at := x86_local_operand(f, symbol, "%r10")
	if type_size(&f.c.pool.types, type_id) == 4 {
		x86_emit(f, "cvtsd2ss %%xmm0, %%xmm1")
		x86_emit(f, "movss %%xmm1, %s", at)
		return
	}
	x86_emit(f, "movsd %%xmm0, %s", at)
}

// x86_float_literal loads a floating point constant into %xmm0, or, for an
// imaginary constant, leaves the address of the complex value it stands for in %rax.
x86_float_literal :: proc(f: ^X86, node: NodeId, literal: FloatLiteral) {
	value, ok := float_literal_value(literal)
	if !ok {
		codegen_error(f.c, node, "cannot read the floating point constant %s", literal.text)
		return
	}
	// A float literal is a float, so its value is rounded to that precision before
	// it is written out: 1.1f and 1.1 are different numbers (6.4.4.2).
	if f.c.ast.nodes[node].type != TYPE_NONE && type_size(&f.c.pool.types, f.c.ast.nodes[node].type) == 4 {
		value = f64(f32(value))
	}
	if literal.imaginary {
		x86_imaginary_literal(f, node, value)
		return
	}
	label := codegen_float_label(f.c, value)
	x86_emit(f, "movsd %s(%%rip), %%xmm0", label)
}

// x86_imaginary_literal builds the value of an imaginary constant: the real part is
// zero and the imaginary part is the number the constant spells, which is how a
// constant with an imaginary type is used where there is no imaginary type
// (6.4.4.2p4, 6.2.5p13).
x86_imaginary_literal :: proc(f: ^X86, node: NodeId, value: f64) {
	types := &f.c.pool.types
	type_id := f.c.ast.nodes[node].type
	element := x86_complex_element(types, type_id)
	// A long double part is sixteen bytes, and the value is built in the spare area
	// of the frame rather than in a slot of the node's own, which holds the sixteen
	// bytes of a narrower complex value.
	if x86_is_long_double(types, element) {
		f.spare_used += 32
		offset := int(f.spare_start - f.spare_used + 32)
		label := codegen_float_label(f.c, value)
		for step in 0 ..< 4 {
			x86_emit(f, "movq $0, -%d(%%rbp)", offset - 8 * step)
		}
		x86_emit(f, "movsd %s(%%rip), %%xmm0", label)
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", offset - 24)
		x86_emit(f, "fldl -%d(%%rbp)", offset - 24)
		x86_emit(f, "fstpt -%d(%%rbp)", offset - 16)
		x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
		return
	}
	half := x86_complex_half(types, type_id)
	offset := x86_complex_temp(f, node)
	// A float part holds the value rounded to that precision (6.4.4.2).
	rounded := value
	if half == 4 {
		rounded = f64(f32(value))
	}
	label := codegen_float_label(f.c, rounded)
	if half == 4 {
		x86_emit(f, "movl $0, -%d(%%rbp)", offset)
		x86_emit(f, "movsd %s(%%rip), %%xmm0", label)
		x86_emit(f, "cvtsd2ss %%xmm0, %%xmm0")
		x86_emit(f, "movss %%xmm0, -%d(%%rbp)", offset - 4)
	} else {
		x86_emit(f, "movq $0, -%d(%%rbp)", offset)
		x86_emit(f, "movsd %s(%%rip), %%xmm0", label)
		x86_emit(f, "movsd %%xmm0, -%d(%%rbp)", offset - 8)
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
}

// number_parse_float reads the value of a floating point constant. The parser
// keeps the spelling of the literal, so this is where it becomes a number. A hex
// float is not read yet, and says so instead of guessing.
// float_literal_value is the value of a floating point constant: what its text says,
// or the value the compiler gave it, which is how an infinity and a NaN are written.
float_literal_value :: proc(literal: FloatLiteral) -> (value: f64, ok: bool) {
	if literal.has_value {
		return literal.value, true
	}
	return number_parse_float(literal.text)
}

number_parse_float :: proc(text: string) -> (value: f64, ok: bool) {
	digits := strings.trim_right(text, "fFlLiI")
	if strings.has_prefix(digits, "0x") || strings.has_prefix(digits, "0X") {
		return number_parse_hex_float(digits)
	}
	parsed, parsed_ok := strconv.parse_f64(digits)
	if !parsed_ok && math.is_inf(parsed) {
		// A constant too large for a double is the infinity it rounds to, which is
		// what gcc does with one: it warns that the constant exceeds the range of the
		// type and carries on, and <math.h> leans on that when it writes INFINITY as
		// 1e5000f because the compiler has no builtin to ask for one (6.4.4.2p5).
		return parsed, true
	}
	return parsed, parsed_ok
}

// number_parse_hex_float reads a hexadecimal floating constant (6.4.4.2): a
// hexadecimal significand with a binary exponent after 'p', as in 0x1.8p3, which
// is 1.5 times two to the third, or 12.
number_parse_hex_float :: proc(text: string) -> (value: f64, ok: bool) {
	rest := text[2:]
	mantissa := 0.0
	scale := 1.0
	digits := 0
	fraction := false
	i := 0
	for i < len(rest) {
		c := rest[i]
		if c == '.' {
			if fraction {
				return 0, false
			}
			fraction = true
			i += 1
			continue
		}
		if !is_hex_digit(c) {
			break
		}
		if fraction {
			scale /= 16
			mantissa += f64(hex_digit_value(c)) * scale
		} else {
			mantissa = mantissa * 16 + f64(hex_digit_value(c))
		}
		digits += 1
		i += 1
	}
	if digits == 0 || i >= len(rest) || (rest[i] != 'p' && rest[i] != 'P') {
		return 0, false
	}
	exponent, exp_ok := strconv.parse_int(rest[i + 1:])
	if !exp_ok {
		return 0, false
	}
	return mantissa * pow2(exponent), true
}

// pow2 is two to an integer power, built by squaring so that a large exponent
// costs a handful of multiplications.
pow2 :: proc(exponent: int) -> f64 {
	if exponent < 0 {
		return 1 / pow2(-exponent)
	}
	result := 1.0
	base := 2.0
	power := exponent
	for power > 0 {
		if power & 1 == 1 {
			result *= base
		}
		base *= base
		power >>= 1
	}
	return result
}

// x86_float_binary writes an arithmetic or comparison operator with at least
// one floating point operand.
x86_float_binary :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) {
	#partial switch expression.op {
	case .Less, .Greater, .LessEqual, .GreaterEqual, .Equal, .NotEqual:
		x86_float_compare(f, expression)
		return
	}
	x86_expr_as_double(f, expression.left)
	x86_push_double(f)
	x86_expr_as_double(f, expression.right)
	// %xmm0 holds the right side, %xmm1 the left one.
	x86_pop_double(f)
	x86_emit(f, "movapd %%xmm0, %%xmm2")
	x86_emit(f, "movapd %%xmm1, %%xmm0")
	x86_emit(f, "movapd %%xmm2, %%xmm1")
	#partial switch expression.op {
	case .Add:
		x86_emit(f, "addsd %%xmm1, %%xmm0")
	case .Sub:
		x86_emit(f, "subsd %%xmm1, %%xmm0")
	case .Mul:
		x86_emit(f, "mulsd %%xmm1, %%xmm0")
	case .Div:
		x86_emit(f, "divsd %%xmm1, %%xmm0")
	case:
		codegen_error(f.c, node, "this operator does not take floating point operands")
	}
}

// x86_float_compare writes a comparison of two floating point values. The
// result is an int in %rax, 1 or 0.
x86_float_compare :: proc(f: ^X86, expression: BinaryExpr) {
	x86_expr_as_double(f, expression.left)
	x86_push_double(f)
	x86_expr_as_double(f, expression.right)
	x86_pop_double(f)
	// %xmm0 is the left side, %xmm1 the right one after the swap below.
	x86_emit(f, "movapd %%xmm0, %%xmm2")
	x86_emit(f, "movapd %%xmm1, %%xmm0")
	x86_emit(f, "movapd %%xmm2, %%xmm1")
	// Now %xmm0 holds the left side and %xmm1 the right one.
	#partial switch expression.op {
	case .Equal:
		x86_emit(f, "ucomisd %%xmm1, %%xmm0")
		x86_emit(f, "sete %%al")
		x86_emit(f, "setnp %%cl")
		x86_emit(f, "andb %%cl, %%al")
	case .NotEqual:
		x86_emit(f, "ucomisd %%xmm1, %%xmm0")
		x86_emit(f, "setne %%al")
		x86_emit(f, "setp %%cl")
		x86_emit(f, "orb %%cl, %%al")
	case .Less:
		// seta on the reversed operands is false when the values are unordered.
		x86_emit(f, "ucomisd %%xmm0, %%xmm1")
		x86_emit(f, "seta %%al")
	case .Greater:
		x86_emit(f, "ucomisd %%xmm1, %%xmm0")
		x86_emit(f, "seta %%al")
	case .LessEqual:
		x86_emit(f, "ucomisd %%xmm0, %%xmm1")
		x86_emit(f, "setae %%al")
	case .GreaterEqual:
		x86_emit(f, "ucomisd %%xmm1, %%xmm0")
		x86_emit(f, "setae %%al")
	}
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_float_negate writes a unary minus on a floating point value.
x86_float_negate :: proc(f: ^X86, type_id: TypeId) {
	_ = type_id
	// Negating a floating point value is subtracting it from negative zero, which
	// gives the value with its sign turned over for every value, both zeros
	// included; subtracting from positive zero turns -0.0 into +0.0 (6.5.3.3).
	x86_emit(f, "movsd %%xmm0, %%xmm1")
	x86_emit(f, "movsd %s(%%rip), %%xmm0", codegen_float_label(f.c, transmute(f64)u64(0x8000000000000000)))
	x86_emit(f, "subsd %%xmm1, %%xmm0")
}

// x86_float_cast converts the value of an expression to another type, which is
// an integer or a floating point type.
x86_float_cast :: proc(f: ^X86, from, to: TypeId) {
	types := &f.c.pool.types
	from_float := x86_is_float(types, from)
	to_float := x86_is_float(types, to)
	// A long double is an object in memory, so a value leaving that type is read
	// out of it here, narrowed to a double on the way.
	if x86_is_long_double(types, from) {
		if to_float {
			x86_long_double_to_xmm(f, to)
			return
		}
		if x86_is_bool(types, to) {
			x86_long_double_to_xmm(f, TYPE_INT)
			x86_double_to_bool(f)
			return
		}
		x86_long_double_to_xmm(f, to)
		x86_double_to_int(f, to)
		return
	}
	if x86_is_bool(types, to) {
		// A _Bool is decided by comparing with zero, not by truncating: 0.5 is
		// true, where the integer it truncates to is 0 (6.3.1.2).
		x86_double_to_bool(f)
		return
	}
	if from_float && to_float {
		// Both are held as a double, so the cast is already done.
		return
	}
	if to_float {
		x86_int_to_double(f, from)
		return
	}
	x86_double_to_int(f, to)
}

// x86_float_test is what a condition does with a floating point value: it is
// true when it is not zero, and a NaN is true as well.
x86_float_test :: proc(f: ^X86) {
	x86_emit(f, "xorpd %%xmm1, %%xmm1")
	x86_emit(f, "ucomisd %%xmm1, %%xmm0")
	x86_emit(f, "setne %%al")
	x86_emit(f, "setp %%cl")
	x86_emit(f, "orb %%cl, %%al")
	x86_emit(f, "movzbq %%al, %%rax")
	_ = fmt.tprintf("")
}

// x86_load_typed loads the object at the address in %rax, into %xmm0 when it is
// a floating point object and into %rax otherwise.
x86_load_typed :: proc(f: ^X86, type_id: TypeId) {
	if x86_is_complex(&f.c.pool.types, type_id) {
		return // two reals stay where they are; the value is their address
	}
	if x86_is_long_double(&f.c.pool.types, type_id) {
		return // 80 bits stay where they are; the value is their address
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_load_float(f, type_id)
		return
	}
	x86_load(f, type_id)
}

// x86_cast converts the value of an expression from one type to another, taking
// the floating point cases as well as the integer ones.
x86_cast :: proc(f: ^X86, node: NodeId, operand: NodeId, from, to: TypeId) {
	types := &f.c.pool.types
	// An array or a function converted to a pointer decays to the address of what it
	// is rather than being loaded as a value (6.3.2.1).
	if type_is_array(types, from) || type_is_function(types, from) {
		x86_addr(f, operand)
		return
	}
	// A long double is an object in the frame, so a value converted to one is built
	// there and the expression is the address of that object (3.2.3).
	if x86_is_long_double(types, to) {
		x86_long_double_operand(f, operand)
		return
	}
	if x86_is_complex(types, from) || x86_is_complex(types, to) {
		x86_complex_cast(f, node, operand, from, to)
		return
	}
	if x86_is_float(types, from) || x86_is_float(types, to) {
		x86_expr(f, operand)
		x86_float_cast(f, from, to)
		return
	}
	x86_expr(f, operand)
	// A _Bool is decided by comparing with zero, not by keeping the low byte:
	// (int)256 is true, where its low byte is 0 (6.3.1.2).
	if x86_is_bool(types, to) {
		x86_bool_value(f, to)
		return
	}
	x86_convert(f, from, to)
}

// x86_condition writes the code of a condition and leaves its truth value in
// %rax: a floating point condition is true when it is not zero, a NaN included.
x86_condition :: proc(f: ^X86, node: NodeId) {
	type_id := f.c.ast.nodes[node].type
	if x86_is_complex(&f.c.pool.types, type_id) {
		x86_complex_test(f, node)
		return
	}
	if x86_is_long_double(&f.c.pool.types, type_id) {
		x86_long_double_test(f, node)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_expr_as_double(f, node)
		x86_float_test(f)
		return
	}
	x86_expr(f, node)
}

// x86_float_compound_assign writes "a += b" and its relatives when the object
// holds a floating point value.
x86_float_compound_assign :: proc(f: ^X86, expression: AssignExpr, type_id: TypeId) {
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_load_float(f, type_id)
	x86_push_double(f)
	x86_expr_as_double(f, expression.value)
	x86_pop_double(f)
	// %xmm1 holds the old value, %xmm0 the right side: put them the other way.
	x86_emit(f, "movapd %%xmm0, %%xmm2")
	x86_emit(f, "movapd %%xmm1, %%xmm0")
	x86_emit(f, "movapd %%xmm2, %%xmm1")
	#partial switch expression.op {
	case .AddAssign:
		x86_emit(f, "addsd %%xmm1, %%xmm0")
	case .SubAssign:
		x86_emit(f, "subsd %%xmm1, %%xmm0")
	case .MulAssign:
		x86_emit(f, "mulsd %%xmm1, %%xmm0")
	case .DivAssign:
		x86_emit(f, "divsd %%xmm1, %%xmm0")
	case:
		codegen_error(f.c, expression.target, "this operator does not take floating point operands")
	}
	x86_emit(f, "popq %%rcx")
	x86_store_float(f, type_id)
}
