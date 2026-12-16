package main

// The conversions C applies without a cast (6.3), the constant values that
// declarations need, and the checking of initializers.

// sema_check_assign reports a value that cannot be stored in a target of
// another type. `what` names the context for the message: assignment, return,
// argument or initializer.
sema_check_assign :: proc(s: ^Sema, node: NodeId, target, value: TypeId, what: string) {
	types := &s.pool.types
	if type_can_coerce(types, value, target) {
		return
	}
	if type_is_pointer(types, type_strip_atomic(types, target)) && sema_is_null_constant(s, node, value) {
		return
	}
	sema_error(s, node, "cannot use a value of type %s for the %s of type %s", type_string(s, value), what, type_string(s, target))
}

// sema_is_null_constant reports whether an expression is the null pointer
// constant, the integer constant 0 (6.3.2.3).
sema_is_null_constant :: proc(s: ^Sema, node: NodeId, type_id: TypeId) -> bool {
	if !type_is_integer(&s.pool.types, type_id) {
		return false
	}
	value, ok := sema_constant(s, node)
	return ok && value == 0
}

// sema_promote is the integer promotion (6.3.1.1): a type narrower than int
// becomes int.
sema_promote :: proc(s: ^Sema, node: NodeId, type_id: TypeId) -> TypeId {
	types := &s.pool.types
	t := type_strip_atomic(types, type_id)
	#partial switch data in types_get(types, t).data {
	case IntType:
		if data.kind == .Char || data.kind == .Short {
			return TYPE_INT
		}
	case BoolType, EnumeratedType:
		return TYPE_INT
	}
	return t
}

// sema_usual_arithmetic is the type both operands of an arithmetic operator or
// a comparison are converted to (6.3.1.8).
sema_usual_arithmetic :: proc(s: ^Sema, a, b: TypeId) -> TypeId {
	types := &s.pool.types
	left := sema_promote(s, NULL_NODE, a)
	right := sema_promote(s, NULL_NODE, b)
	if type_same_unqualified(types, left, right) {
		return left
	}
	if type_is_floating(types, left) || type_is_floating(types, right) {
		return sema_wider_float(s, left, right)
	}
	// Two complex sides of different widths give the wider one, the way two floats
	// do, rather than the left side (6.3.1.8).
	if _, is_complex := types_get(types, left).data.(ComplexType); is_complex {
		return sema_wider_float(s, left, right)
	}
	if _, is_complex := types_get(types, right).data.(ComplexType); is_complex {
		return sema_wider_float(s, left, right)
	}
	return sema_integer_arithmetic(s, left, right)
}

@(private = "file")
sema_wider_float :: proc(s: ^Sema, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	complex := false
	left_complex, left_is_complex := types_get(types, left).data.(ComplexType)
	right_complex, right_is_complex := types_get(types, right).data.(ComplexType)
	complex = left_is_complex || right_is_complex
	// The widest kind of the two sides wins, and a float side stays a float: C
	// converts a float and a double to double, and two floats to float (6.3.1.8).
	kind := FloatKind.Float
	for type_id in ([]TypeId{left, right}) {
		#partial switch data in types_get(types, type_id).data {
		case FloatType:
			kind = wider_float_kind(kind, data.kind)
		case ComplexType:
			kind = wider_float_kind(kind, data.kind)
		}
	}
	_ = left_complex
	_ = right_complex
	if complex {
		switch kind {
		case .Float:
			return TYPE_COMPLEX_FLOAT
		case .Double:
			return TYPE_COMPLEX_DOUBLE
		case .LongDouble:
			return TYPE_COMPLEX_LDOUBLE
		}
	}
	switch kind {
	case .Float:
		return TYPE_FLOAT
	case .Double:
		return TYPE_DOUBLE
	case .LongDouble:
		return TYPE_LDOUBLE
	}
	return TYPE_DOUBLE
}

@(private = "file")
wider_float_kind :: proc(a, b: FloatKind) -> FloatKind {
	if a == .LongDouble || b == .LongDouble {
		return .LongDouble
	}
	if a == .Double || b == .Double {
		return .Double
	}
	return .Float
}

// sema_integer_arithmetic is the usual arithmetic conversion of two integer
// types: the wider rank wins, and a signed type gives way to an unsigned one of
// the same or a wider rank.
@(private = "file")
sema_integer_arithmetic :: proc(s: ^Sema, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	left_int, left_ok := types_get(types, left).data.(IntType)
	right_int, right_ok := types_get(types, right).data.(IntType)
	if !left_ok || !right_ok {
		return TYPE_INT
	}
	if left_int.is_signed == right_int.is_signed {
		return int_rank(left_int) >= int_rank(right_int) ? left : right
	}
	signed, unsigned := left, right
	signed_int, unsigned_int := left_int, right_int
	if !left_int.is_signed {
		signed, unsigned = right, left
		signed_int, unsigned_int = right_int, left_int
	}
	if int_rank(unsigned_int) >= int_rank(signed_int) {
		return unsigned
	}
	// The signed type has the higher rank. It holds every value of the unsigned one
	// only when it is also wider: long long and unsigned long are both 64 bits, so
	// neither holds the other and both sides become unsigned long long (6.3.1.8).
	if type_size(types, signed) > type_size(types, unsigned) {
		return signed
	}
	return sema_unsigned_counterpart(s, signed)
}

// sema_unsigned_counterpart is the unsigned type of the same rank and width, which
// is what both sides of an operator become when neither the unsigned type's rank
// nor the signed type's width settles it (6.3.1.8).
sema_unsigned_counterpart :: proc(s: ^Sema, type_id: TypeId) -> TypeId {
	value, ok := types_get(&s.pool.types, type_id).data.(IntType)
	if !ok {
		return type_id
	}
	switch value.kind {
	case .Char:
		return TYPE_UCHAR
	case .Short:
		return TYPE_USHORT
	case .Int:
		return TYPE_UINT
	case .Long:
		return TYPE_ULONG
	case .LongLong:
		return TYPE_ULLONG
	}
	return type_id
}

int_rank :: proc(value: IntType) -> int {
	switch value.kind {
	case .Char:
		return 1
	case .Short:
		return 2
	case .Int:
		return 3
	case .Long:
		return 4
	case .LongLong:
		return 5
	}
	return 3
}

// type_unqualified is the type without its top level qualifiers.
type_unqualified :: proc(s: ^Sema, id: TypeId) -> TypeId {
	return types_unqualified(&s.pool.types, id)
}

// ---------------------------------------------------------------------------
// Integer constant expressions (6.6)
// ---------------------------------------------------------------------------

// sema_constant evaluates an integer constant expression. It returns the value
// and whether the expression was one.
sema_constant :: proc(s: ^Sema, node: NodeId) -> (value: i64, ok: bool) {
	if node == NULL_NODE {
		return 0, false
	}
	// A call may be one of the builtins that stand for something simpler, and the
	// checker is what lowers it: an array bound is worked out before the expression
	// in it has been checked, so the lowering has to happen here (6.6).
	if _, is_call := s.ast.nodes[node].data.(CallExpr); is_call && s.ast.nodes[node].type == TYPE_NONE {
		_ = sema_expr(s, node)
	}
	#partial switch data in s.ast.nodes[node].data {
	case IntLiteral:
		return i64(data.value), true
	case CharLiteral:
		return i64(data.value), true
	case IdentExpr:
		// The name was resolved when the expression was checked, and that symbol is
		// used first: a lookup by name finds only the scopes that outlive checking,
		// so an enumerator declared in a block would be missed. Code generation
		// works the value out again for a case label, where no scope is left.
		symbol := s.ast.nodes[node].symbol
		if symbol == NO_SYMBOL {
			symbol = sema_lookup(s, pool_intern_string(s.pool, data.name))
			// The symbol is kept on the node, so that a later pass with no scopes
			// left, such as code generation working a case value out again, finds
			// the same one: an enumerator declared in a block lives only in the
			// scope that has gone by then.
			if symbol != NO_SYMBOL {
				s.ast.nodes[node].symbol = symbol
			}
		}
		if symbol != NO_SYMBOL && s.symbols[symbol].kind == .Enumerator {
			return s.symbols[symbol].value, true
		}
	case ParenExpr:
		return sema_constant(s, data.inner)
	case UnaryExpr:
		return sema_constant_unary(s, data)
	case BinaryExpr:
		return sema_constant_binary(s, data)
	case CondExpr:
		cond, cond_ok := sema_constant(s, data.cond)
		if !cond_ok {
			return 0, false
		}
		return sema_constant(s, cond != 0 ? data.then_expr : data.else_expr)
	case CastExpr:
		return sema_constant_cast(s, data)
	case OffsetOfExpr:
		// An offset is a constant of the layout, so it is worked out here too: a
		// static initializer asks for its value without walking the expression
		// again (6.6).
		offset, offset_ok := offsetof_value(s, node, data)
		if !offset_ok {
			return 0, false
		}
		s.ast.nodes[node].data = NodeData(IntLiteral{value = offset, base = .Decimal, suffix = .None})
		return i64(offset), true
	case SizeofTypeExpr:
		return i64(type_size(&s.pool.types, sema_type_name_type(s, data.type))), true
	case SizeofExpr:
		// The operand is checked here, since a constant expression is worked out
		// before the statement around it is: "sizeof(x)" of an object has to know
		// the type of x (6.5.3.4). The type is the one the operand has on its own,
		// not the pointer an array would become. Only an operand that has no type
		// yet is checked: a pass that runs after checking, such as code generation
		// asking whether an array bound is a constant, asks the same question with
		// no scope left to answer it, and a name in the operand would then be
		// reported as undeclared.
		type_id := sema_checked_type(s, data.operand)
		if type_id == TYPE_NONE {
			return 0, false
		}
		return i64(type_size(&s.pool.types, type_id)), true
	case AlignofExpr:
		return i64(type_align(&s.pool.types, sema_type_name_type(s, data.type))), true
	}
	return 0, false
}

@(private = "file")
sema_constant_unary :: proc(s: ^Sema, expression: UnaryExpr) -> (i64, bool) {
	if expression.op == .AddressOf {
		// &((T *)0)->m is the distance to m from the null pointer, which gcc counts
		// as an integer constant expression: it is how <stddef.h> writes offsetof
		// when the compiler has no builtin for it (6.6p6).
		return sema_object_offset(s, expression.operand)
	}
	operand, ok := sema_constant(s, expression.operand)
	if !ok {
		return 0, false
	}
	#partial switch expression.op {
	case .Plus:
		return operand, true
	case .Minus:
		return -operand, true
	case .BitNot:
		return ~operand, true
	case .LogicalNot:
		return operand == 0 ? 1 : 0, true
	}
	return 0, false
}

// sema_comparison_value is the 0 or 1 a comparison of two constants gives.
@(private = "file")
sema_comparison_value :: proc(op: BinaryOp, left, right: i64) -> i64 {
	#partial switch op {
	case .Equal:
		return left == right ? 1 : 0
	case .NotEqual:
		return left != right ? 1 : 0
	case .Less:
		return left < right ? 1 : 0
	case .LessEqual:
		return left <= right ? 1 : 0
	case .Greater:
		return left > right ? 1 : 0
	case .GreaterEqual:
		return left >= right ? 1 : 0
	}
	return 0
}

@(private = "file")
sema_constant_binary :: proc(s: ^Sema, expression: BinaryExpr) -> (i64, bool) {
	// Comparing two addresses in the null object is a constant: gcc folds a static
	// assertion written with them, which is how a header checks a layout (6.6p6).
	if expression.op == .Equal || expression.op == .NotEqual || expression.op == .Less ||
	   expression.op == .LessEqual || expression.op == .Greater || expression.op == .GreaterEqual {
		left, left_ok := sema_null_address(s, expression.left)
		right, right_ok := sema_null_address(s, expression.right)
		if left_ok && right_ok {
			return sema_comparison_value(expression.op, left, right), true
		}
	}
	// The distance between two addresses in the null object is an integer constant:
	// (char *)&((T *)0)->m - (char *)0 is the offset of m (6.6p6).
	if expression.op == .Add || expression.op == .Sub {
		if left, left_ok := sema_null_address(s, expression.left); left_ok {
			if right, right_ok := sema_null_address(s, expression.right); right_ok {
				return expression.op == .Add ? left + right : left - right, true
			}
			if right, right_ok := sema_constant(s, expression.right); right_ok {
				return expression.op == .Add ? left + right : left - right, true
			}
		}
	}
	left, left_ok := sema_constant(s, expression.left)
	if !left_ok {
		return 0, false
	}
	right, right_ok := sema_constant(s, expression.right)
	if !right_ok {
		return 0, false
	}
	// A comparison between an unsigned operand and a signed one is made unsigned,
	// so -1 < 1u is false (6.3.1.8).
	left_type := s.ast.nodes[expression.left].type
	right_type := s.ast.nodes[expression.right].type
	if left_type != TYPE_NONE && right_type != TYPE_NONE {
		if unsigned := sema_usual_arithmetic(s, left_type, right_type); !x86_is_signed(&s.pool.types, type_strip_atomic(&s.pool.types, unsigned)) {
		#partial switch expression.op {
			case .Less:
				return u64(left) < u64(right) ? 1 : 0, true
			case .Greater:
				return u64(left) > u64(right) ? 1 : 0, true
			case .LessEqual:
				return u64(left) <= u64(right) ? 1 : 0, true
			case .GreaterEqual:
				return u64(left) >= u64(right) ? 1 : 0, true
			case:
			}
		}
	}
	if expression.op == .ShiftLeft || expression.op == .ShiftRight {
		return sema_constant_shift(s, expression, left, right)
	}
	return constant_apply(expression.op, left, right)
}

// sema_constant_shift applies a shift in the type of its left operand, which is
// the type the result has: a right shift of an unsigned value brings zeros in
// where a signed one brings copies of its sign bit, and the value keeps only the
// bits its type has room for (6.5.7).
@(private = "file")
sema_constant_shift :: proc(s: ^Sema, expression: BinaryExpr, left, right: i64) -> (i64, bool) {
	types := &s.pool.types
	left_type := s.ast.nodes[expression.left].type
	if left_type == TYPE_NONE || right < 0 {
		return constant_shift(expression.op, left, right)
	}
	value := type_strip_atomic(types, left_type)
	bits := type_size(types, value) * 8
	if expression.op == .ShiftLeft {
		return truncate_to_type(s, left << u64(right), left_type), true
	}
	if x86_is_signed(types, value) {
		return truncate_to_type(s, left >> u64(right), left_type), true
	}
	mask := bits >= 64 ? ~u64(0) : (u64(1) << u64(bits)) - 1
	return truncate_to_type(s, i64((u64(left) & mask) >> u64(right)), left_type), true
}

// constant_apply applies one binary operator to two constant operands.
@(private = "file")
constant_apply :: proc(op: BinaryOp, left, right: i64) -> (i64, bool) {
	#partial switch op {
	case .Add:
		return left + right, true
	case .Sub:
		return left - right, true
	case .Mul:
		return left * right, true
	case .BitAnd:
		return left & right, true
	case .BitOr:
		return left | right, true
	case .BitXor:
		return left ~ right, true
	case .Div, .Mod:
		return constant_divide(op, left, right)
	case .ShiftLeft, .ShiftRight:
		return constant_shift(op, left, right)
	case .Less, .Greater, .LessEqual, .GreaterEqual, .Equal, .NotEqual:
		return constant_compare(op, left, right)
	case .LogicalAnd:
		return left != 0 && right != 0 ? 1 : 0, true
	case .LogicalOr:
		return left != 0 || right != 0 ? 1 : 0, true
	case:
		return 0, false
	}
}

@(private = "file")
constant_divide :: proc(op: BinaryOp, left, right: i64) -> (i64, bool) {
	if right == 0 {
		return 0, false
	}
	if op == .Div {
		return left / right, true
	}
	return left % right, true
}

@(private = "file")
constant_shift :: proc(op: BinaryOp, left, right: i64) -> (i64, bool) {
	if op == .ShiftLeft {
		return left << u64(right), true
	}
	return left >> u64(right), true
}

@(private = "file")
constant_compare :: proc(op: BinaryOp, left, right: i64) -> (i64, bool) {
	#partial switch op {
	case .Less:
		return left < right ? 1 : 0, true
	case .Greater:
		return left > right ? 1 : 0, true
	case .LessEqual:
		return left <= right ? 1 : 0, true
	case .GreaterEqual:
		return left >= right ? 1 : 0, true
	case .Equal:
		return left == right ? 1 : 0, true
	case .NotEqual:
		return left != right ? 1 : 0, true
	}
	return 0, false
}

@(private = "file")
sema_constant_cast :: proc(s: ^Sema, expression: CastExpr) -> (i64, bool) {
	// The conversion a call puts around an argument has no type name: the value is
	// the operand's, which the call truncates where it is passed (6.5.2.2p6).
	if expression.type == NULL_NODE {
		return sema_constant(s, expression.operand)
	}
	target := sema_type_name_type(s, expression.type)
	if !type_is_integer(&s.pool.types, target) {
		return 0, false
	}
	// A floating constant is one of the operands an integer constant expression may
	// have, as long as it is the immediate operand of a cast (6.6p6).
	if value, is_float := sema_constant_float(s, expression.operand); is_float {
		return truncate_to_type(s, i64(value), target), true
	}
	operand, ok := sema_constant(s, expression.operand)
	if !ok {
		// (size_t)&((T *)0)->m is the offset of m, an address in the null object cast
		// to an integer type (6.6p6).
		offset, offset_ok := sema_null_address(s, expression.operand)
		if !offset_ok {
			return 0, false
		}
		return truncate_to_type(s, offset, target), true
	}
	return truncate_to_type(s, operand, target), true
}

// sema_null_address is the distance from the null pointer to the object a pointer
// expression names, when that expression is built from the null pointer alone:
// &((T *)0)->m is the offset of m. gcc counts one as an integer constant
// expression, which is what <stddef.h> leans on when it writes offsetof without a
// builtin (6.6p6).
@(private = "file")
sema_null_address :: proc(s: ^Sema, node: NodeId) -> (offset: i64, ok: bool) {
	types := &s.pool.types
	#partial switch data in s.ast.nodes[node].data {
	case ParenExpr:
		return sema_null_address(s, data.inner)
	case CastExpr:
		if type_is_pointer(types, type_strip_atomic(types, sema_checked_type(s, node))) {
			// A cast between pointer types does not move the address, and a cast from
			// an integer constant is that many bytes from the null pointer.
			if offset, is_address := sema_null_address(s, data.operand); is_address {
				return offset, true
			}
			return sema_constant(s, data.operand)
		}
	case UnaryExpr:
		if data.op == .AddressOf {
			return sema_object_offset(s, data.operand)
		}
	case IntLiteral:
		// The null pointer constant, which is the only integer a pointer here is
		// built from.
		if data.value == 0 {
			return 0, true
		}
	case BinaryExpr:
		if data.op != .Add && data.op != .Sub {
			return 0, false
		}
		left, left_ok := sema_null_address(s, data.left)
		if !left_ok {
			return 0, false
		}
		right, right_ok := sema_constant(s, data.right)
		if !right_ok {
			right, right_ok = sema_null_address(s, data.right)
		}
		if !right_ok {
			return 0, false
		}
		return data.op == .Add ? left + right : left - right, true
	}
	return 0, false
}

// sema_object_offset is the distance from the null pointer to the object an lvalue
// designates, which is known only while the lvalue is reached from a null pointer.
@(private = "file")
sema_object_offset :: proc(s: ^Sema, node: NodeId) -> (offset: i64, ok: bool) {
	types := &s.pool.types
	#partial switch data in s.ast.nodes[node].data {
	case ParenExpr:
		return sema_object_offset(s, data.inner)
	case UnaryExpr:
		// *p is the object p points at.
		if data.op == .Deref {
			return sema_null_address(s, data.operand)
		}
	case MemberExpr:
		// p->m walks the object p points at, and p.m walks the object itself.
		base: i64
		base_ok: bool
		if data.is_arrow {
			base, base_ok = sema_null_address(s, data.object)
		} else {
			base, base_ok = sema_object_offset(s, data.object)
		}
		if !base_ok {
			return 0, false
		}
		member, member_ok := sema_member_offset(s, sema_checked_type(s, data.object), data.name)
		if !member_ok {
			return 0, false
		}
		return base + member, true
	case IndexExpr:
		base, base_ok := sema_object_offset(s, data.array)
		index, index_ok := sema_constant(s, data.index)
		if !base_ok || !index_ok {
			return 0, false
		}
		element := sema_checked_type(s, node)
		if element == TYPE_NONE {
			return 0, false
		}
		return base + index * i64(type_size(types, element)), true
	}
	return 0, false
}

// sema_checked_type is the type of an expression, checking it first when the type is
// not there yet: an enum value is worked out before the expression that gives it has
// been checked.
@(private = "file")
sema_checked_type :: proc(s: ^Sema, node: NodeId) -> TypeId {
	if type := s.ast.nodes[node].type; type != TYPE_NONE {
		return type
	}
	return sema_expr(s, node)
}

// sema_member_offset is the distance from the start of an object to one of its
// members, which is worked out from the layout of the record.
@(private = "file")
sema_member_offset :: proc(s: ^Sema, type_id: TypeId, name: string) -> (offset: i64, ok: bool) {
	types := &s.pool.types
	stripped := type_strip_atomic(types, type_id)
	if pointer, is_pointer := types_get(types, stripped).data.(PointerType); is_pointer {
		stripped = type_strip_atomic(types, pointer.pointee)
	}
	record, is_record := types_get(types, stripped).data.(RecordType)
	if !is_record {
		return 0, false
	}
	path := make([dynamic]int, context.temp_allocator)
	defer delete(path)
	if !record_field_path(types, record, pool_intern_string(s.pool, name), &path) {
		return 0, false
	}
	return i64(record_field_offset(types, record, path[:])), true
}

// sema_constant_double is the value of a floating constant expression: a floating
// constant, an integer constant it converts from, a cast between them, and the
// arithmetic over those (6.6p6). It is what an object with static storage duration
// may start with when its type is a floating point one.
sema_constant_double :: proc(s: ^Sema, node: NodeId) -> (value: f64, ok: bool) {
	types := &s.pool.types
	if node == NULL_NODE {
		return 0, false
	}
	#partial switch data in s.ast.nodes[node].data {
	case FloatLiteral:
		// An imaginary constant gives the value of its imaginary part, which is what
		// a complex object's part is read from (6.4.4.2p4).
		return float_literal_value(data)
	case IntLiteral:
		return f64(data.value), true
	case CharLiteral:
		return f64(data.value), true
	case ParenExpr:
		return sema_constant_double(s, data.inner)
	case UnaryExpr:
		inner, found := sema_constant_double(s, data.operand)
		if !found {
			return 0, false
		}
		#partial switch data.op {
		case .Plus:
			return inner, true
		case .Minus:
			return -inner, true
		}
		return 0, false
	case BinaryExpr:
		left, left_ok := sema_constant_double(s, data.left)
		right, right_ok := sema_constant_double(s, data.right)
		if !left_ok || !right_ok {
			return 0, false
		}
		#partial switch data.op {
		case .Add:
			return left + right, true
		case .Sub:
			return left - right, true
		case .Mul:
			return left * right, true
		case .Div:
			return left / right, true
		}
		return 0, false
	case CastExpr:
		target := sema_type_name_type(s, data.type)
		if type_is_integer(types, target) {
			// The cast makes an integer, which the caller then reads as a floating
			// point value.
			if integer, found := sema_constant(s, node); found {
				return f64(integer), true
			}
			return 0, false
		}
		return sema_constant_double(s, data.operand)
	}
	return 0, false
}

// sema_constant_float reads a floating constant, with a sign in front of it, which
// is the one floating point operand an integer constant expression may have
// (6.6p6).
@(private = "file")
sema_constant_float :: proc(s: ^Sema, node: NodeId) -> (value: f64, ok: bool) {
	if node == NULL_NODE {
		return 0, false
	}
	#partial switch data in s.ast.nodes[node].data {
	case FloatLiteral:
		// An imaginary constant has a complex type, which no integer constant
		// expression may hold (6.6p6).
		if data.imaginary {
			return 0, false
		}
		return float_literal_value(data)
	case ParenExpr:
		return sema_constant_float(s, data.inner)
	case UnaryExpr:
		if data.op == .Minus || data.op == .Plus {
			inner, inner_ok := sema_constant_float(s, data.operand)
			if !inner_ok {
				return 0, false
			}
			return data.op == .Minus ? -inner : inner, true
		}
	}
	return 0, false
}

// truncate_to_type keeps the bits of an integer that fit in a type, which is
// what a conversion to that type does (6.3.1.3).
@(private = "file")
truncate_to_type :: proc(s: ^Sema, value: i64, type_id: TypeId) -> i64 {
	size := type_size(&s.pool.types, type_id) * 8
	if size >= 64 {
		return value
	}
	shift := 64 - u64(size)
	return (value << shift) >> shift
}

// ---------------------------------------------------------------------------
// Initializers (6.7.8)
// ---------------------------------------------------------------------------

// sema_complete_array gives an array of unknown size the size of the initializer
// that follows it (6.7.8p22).
sema_complete_array :: proc(s: ^Sema, type_id: TypeId, init: NodeId) -> TypeId {
	array, ok := s.pool.types.types[type_id].data.(ArrayType)
	if !ok || array.kind != .Incomplete {
		return type_id
	}
	init_list, is_list := s.ast.nodes[init].data.(InitList)
	if !is_list {
		// "char s[] = "abc"" takes the characters and the null that ends them
		// (6.7.8p14).
		if literal, is_literal := s.ast.nodes[init].data.(StringLiteral); is_literal {
			return types_add_array(&s.pool.types, array.element, u64(len(literal.value)) + 1)
		}
		return type_id
	}
	// The list is walked the same way it will be filled, so that an item after a
	// designator counts for the place it really goes to (6.7.8p17).
	w := InitWalk{ast = s.ast, pool = s.pool, sema = s}
	cursor := init_cursor_start(w, type_id)
	count := u64(0)
	for __index in 0 ..< (init_list.items).count {
		item := ast_list_index(s.ast, init_list.items, __index)
		data := s.ast.nodes[item].data.(InitItem)
		if len(ast_list(s.ast, data.designators)) > 0 {
			if !init_cursor_designate(w, type_id, data.designators, &cursor) {
				continue
			}
		}
		if cursor.done {
			break
		}
		count = max(count, u64(cursor.positions[0]) + 1)
		place, _ := init_cursor_place(w, type_id, cursor)
		if !init_item_whole(w, data.value, place) {
			init_cursor_descend(w, type_id, &cursor)
		}
		init_cursor_advance(w, type_id, &cursor)
	}
	return types_add_array(&s.pool.types, array.element, count)
}

// sema_initializer checks the initializer of a declaration against its type.
sema_initializer :: proc(s: ^Sema, symbol: SymbolId, type_id: TypeId, init: NodeId) {
	sema_init_value(s, type_id, init)
	// A declaration that named nothing has no object to check the value against.
	if symbol == NO_SYMBOL || int(symbol) >= len(s.symbols) {
		return
	}
	if s.symbols[symbol].static_storage && !sema_constant_initializer(s, init) {
		sema_error(s, init, "the initial value of an object with static storage duration must be a constant")
	}
}

// sema_constant_initializer says whether an initializer is one an object with
// static storage duration may have: a constant expression, a string literal or an
// address constant (6.7.8p4, 6.6p9).
sema_constant_initializer :: proc(s: ^Sema, init: NodeId) -> bool {
	if init == NULL_NODE {
		return true
	}
	#partial switch data in s.ast.nodes[init].data {
	case IntLiteral, CharLiteral, FloatLiteral, StringLiteral, SizeofExpr, SizeofTypeExpr, AlignofExpr, OffsetOfExpr:
		return true
	case InitList:
		for __index in 0 ..< (data.items).count {
			item := ast_list_index(s.ast, data.items, __index)
			if !sema_constant_initializer(s, s.ast.nodes[item].data.(InitItem).value) {
				return false
			}
		}
		return true
	case UnaryExpr:
		if data.op == .AddressOf {
			// The address of a static object is a constant, and so is an address in
			// the null object: &((T *)0)->m is a number gcc folds (6.6p6, 6.6p9).
			if _, is_offset := sema_object_offset(s, data.operand); is_offset {
				return true
			}
			return sema_is_static_object(s, data.operand)
		}
		return sema_constant_initializer(s, data.operand)
	case BinaryExpr:
		return sema_constant_initializer(s, data.left) && sema_constant_initializer(s, data.right)
	case CastExpr:
		return sema_constant_initializer(s, data.operand)
	case ParenExpr:
		return sema_constant_initializer(s, data.inner)
	case CondExpr:
		return sema_constant_initializer(s, data.cond) &&
			sema_constant_initializer(s, data.then_expr) &&
			sema_constant_initializer(s, data.else_expr)
	case IdentExpr:
		// An enumerator is a constant, and so is the address an array or a function
		// name stands for; an object is not one, though its address is (6.6p9).
		name := pool_intern_string(s.pool, data.name)
		symbol := sema_lookup(s, name)
		if symbol == NO_SYMBOL {
			return false
		}
		declared := s.symbols[symbol]
		if declared.kind == .Enumerator || declared.kind == .Function {
			return true
		}
		return declared.static_storage && type_is_array(&s.pool.types, declared.type)
	}
	return false
}

// sema_is_static_object says whether an expression names an object that lives for
// the whole program, whose address is an address constant (6.6p9).
sema_is_static_object :: proc(s: ^Sema, node: NodeId) -> bool {
	#partial switch data in s.ast.nodes[node].data {
	case IdentExpr:
		name := pool_intern_string(s.pool, data.name)
		symbol := sema_lookup(s, name)
		if symbol == NO_SYMBOL {
			return false
		}
		return s.symbols[symbol].kind == .Function || s.symbols[symbol].static_storage
	case IndexExpr:
		return sema_is_static_object(s, data.array)
	case MemberExpr:
		return sema_is_static_object(s, data.object)
	case ParenExpr:
		return sema_is_static_object(s, data.inner)
	case UnaryExpr:
		return data.op == .Deref && sema_constant_initializer(s, data.operand)
	}
	return false
}

// sema_init_value checks one initializer for a value of a type, which may be a
// braced list.
sema_init_value :: proc(s: ^Sema, type_id: TypeId, init: NodeId) {
	if init == NULL_NODE {
		return
	}
	if list, is_list := s.ast.nodes[init].data.(InitList); is_list {
		if len(ast_list(s.ast, list.items)) == 0 {
			// An empty initializer list is not C11: a braced list has at least one
			// expression in it (6.7.8p1).
			sema_error(s, init, "an initializer list needs at least one value")
			return
		}
		sema_init_list(s, type_id, list)
		return
	}
	sema_init_item(s, type_id, init)
}

// sema_init_list checks a braced list against a type: each item is checked against
// the place the walk has reached, which follows the designators and the members in
// order (6.7.8).
@(private = "file")
sema_init_list :: proc(s: ^Sema, type_id: TypeId, init: InitList) {
	w := InitWalk{ast = s.ast, pool = s.pool, sema = s}
	// A list that holds one string literal fills an array of char, as the literal
	// alone does (6.7.8p14).
	if literal_node, is_string := init_braced_string(w, init); is_string {
		if array, is_array := init_type(w, type_id).data.(ArrayType); is_array {
			literal := s.ast.nodes[literal_node].data.(StringLiteral)
			sema_init_string(s, array, literal, literal_node)
			return
		}
	}
	cursor := init_cursor_start(w, type_id)
	for __index in 0 ..< (init.items).count {
		item := ast_list_index(s.ast, init.items, __index)
		data := s.ast.nodes[item].data.(InitItem)
		if len(ast_list(s.ast, data.designators)) > 0 {
			if !sema_init_designators(s, type_id, item) {
				continue
			}
			init_cursor_designate(w, type_id, data.designators, &cursor)
		}
		if cursor.done {
			// A list that fills more than the object holds is too long; one that
			// holds more than one value for a scalar is a scalar initializer with
			// excess elements (6.7.9p11), which is how gcc words it too.
			if init_is_aggregate(w, type_id) {
				sema_error(s, item, "there is no place left in %s for this value", type_string(s, type_id))
			} else {
				sema_error(s, item, "excess elements in a scalar initializer")
			}
			return
		}
		place, _ := init_cursor_place(w, type_id, cursor)
		// Braces left out of a nested aggregate: the value fills its first leaf, and
		// the items after it fill the rest (6.7.8p20). A value whose type is the
		// place's own type fills the whole place instead, which is what a call that
		// hands back a struct gives (6.7.8p13); its type is worked out once, here,
		// because which place it fills depends on it.
		if !init_item_whole(w, data.value, place) {
			value_type := sema_value(s, data.value)
			if !init_same_type(w, value_type, place) {
				init_cursor_descend(w, type_id, &cursor)
				place, _ = init_cursor_place(w, type_id, cursor)
			}
			sema_check_assign(s, data.value, place, value_type, "initializer")
			init_cursor_advance(w, type_id, &cursor)
			continue
		}
		sema_init_item(s, place, data.value)
		init_cursor_advance(w, type_id, &cursor)
	}
}

// sema_init_item checks one value against the type of the place it fills: a list
// fills a whole sub-aggregate, a string literal fills an array of char, and
// anything else is a value the type converts to (6.7.8p11).
@(private = "file")
sema_init_item :: proc(s: ^Sema, type_id: TypeId, value: NodeId) {
	types := &s.pool.types
	if list, is_list := s.ast.nodes[value].data.(InitList); is_list {
		sema_init_list(s, type_id, list)
		return
	}
	if literal, is_literal := s.ast.nodes[value].data.(StringLiteral); is_literal {
		if array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType); is_array {
			sema_init_string(s, array, literal, value)
			return
		}
	}
	checked := sema_value(s, value)
	sema_check_assign(s, value, type_id, checked, "initializer")
}

// sema_init_string checks an array of char initialized from a string literal
// (6.7.8p14): the characters fill it, and the null that ends them is written when
// the array has room for it.
sema_init_string :: proc(s: ^Sema, array: ArrayType, literal: StringLiteral, init: NodeId) {
	if type_size(&s.pool.types, array.element) != 1 || !type_is_integer(&s.pool.types, array.element) {
		sema_error(s, init, "a string literal initializes an array of char, not an array of %s", type_string(s, array.element))
		return
	}
	if array.kind == .Fixed && u64(len(literal.value)) > array.count {
		// A string that does not fit is cut to the array and gets no null at the end,
		// which is how a header writes text that runs past a one character array. C
		// makes the too-long initializer a constraint, and gcc answers it with this
		// warning and the truncation, so this does too.
		sema_warning(s, init, "initializer-string for array of '%s' is too long", type_string(s, array.element))
	}
}

// sema_init_designators checks each designator of an item against the type it picks
// from, starting at the object the list initializes, and says whether the chain
// names a place at all (6.7.8p6).
@(private = "file")
sema_init_designators :: proc(s: ^Sema, type_id: TypeId, item: NodeId) -> bool {
	current := type_id
	for __index in 0 ..< (s.ast.nodes[item].data.(InitItem).designators).count {
		designator := ast_list_index(s.ast, s.ast.nodes[item].data.(InitItem).designators, __index)
		next, ok := sema_designated_member(s, current, designator, item)
		if !ok {
			return false
		}
		current = next
	}
	return true
}

// sema_designated_field is the type of the member a name picks out of a record,
// walking through the members that have no name of their own: the names inside one
// belong to the record that holds it (6.7.2.1p13).
@(private = "file")
sema_designated_field :: proc(s: ^Sema, record: RecordType, name: string) -> (TypeId, bool) {
	types := &s.pool.types
	key := pool_intern_string(s.pool, name)
	for field in types_fields(types, record) {
		if field.name == key {
			return field.type, true
		}
		inner, is_record := types_get(types, type_strip_atomic(types, field.type)).data.(RecordType)
		if field.name != NULL_STRING || !is_record {
			continue
		}
		if found, ok := sema_designated_field(s, inner, name); ok {
			return found, true
		}
	}
	return TYPE_NONE, false
}

// sema_designated_member is the type a designator picks inside a type, and it
// reports a designator that names nothing there (6.7.8p6).
@(private = "file")
sema_designated_member :: proc(s: ^Sema, type_id: TypeId, designator: NodeId, item: NodeId) -> (TypeId, bool) {
	types := &s.pool.types
	#partial switch data in s.ast.nodes[designator].data {
	case FieldDesignator:
		record, ok := types_get(types, type_strip_atomic(types, type_id)).data.(RecordType)
		if !ok {
			sema_error(s, item, "'%s' is not a member of %s", data.name, type_string(s, type_id))
			return TYPE_INT, false
		}
		// A name inside a member with no name of its own belongs to the record that
		// holds it, so the search walks through those (6.7.2.1p13).
		if field_type, found := sema_designated_field(s, record, data.name); found {
			return field_type, true
		}
		sema_error(s, item, "there is no member named '%s'", data.name)
		return TYPE_INT, false
	case IndexDesignator:
		array, ok := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
		if !ok {
			sema_error(s, item, "an index designator needs an array, not %s", type_string(s, type_id))
			return TYPE_INT, false
		}
		index, constant := sema_constant(s, data.index)
		if constant && index < 0 {
			sema_error(s, item, "an array index cannot be negative")
			return array.element, false
		}
		if constant && array.kind == .Fixed && u64(index) >= array.count {
			sema_error(s, item, "this array has only %d elements", array.count)
			return array.element, false
		}
		return array.element, true
	}
	return type_id, true
}
