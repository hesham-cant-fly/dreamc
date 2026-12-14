package main

import "core:strings"

// Expressions (ISO/IEC 9899:2011 6.5). sema_expr gives an expression its type,
// which is stored in the node, and reports what does not make sense: an
// undeclared name, a member a struct does not have, a call with the wrong
// arguments, a value of the wrong type.
//
// The conversions C applies silently are applied here: array and function types
// decay to pointers, the integer promotions, the usual arithmetic conversions
// (6.3.1.8) and the assignment conversions (6.5.16.1).

// sema_expr checks an expression and returns its type.
sema_expr :: proc(s: ^Sema, node: NodeId) -> TypeId {
	if node == NULL_NODE {
		return TYPE_NONE
	}
	type_id := sema_expr_kind(s, node)
	s.ast.nodes[node].type = type_id
	return type_id
}

// sema_value is the type an expression has in a context that takes its value,
// where an array or a function becomes a pointer.
sema_value :: proc(s: ^Sema, node: NodeId) -> TypeId {
	return type_decay(&s.pool.types, sema_expr(s, node))
}

sema_expr_kind :: proc(s: ^Sema, node: NodeId) -> TypeId {
	#partial switch data in s.ast.nodes[node].data {
	case IdentExpr:
		return sema_ident_expr(s, node, data)
	case IntLiteral:
		return sema_int_literal_type(data)
	case FloatLiteral:
		return sema_float_literal_type(data)
	case CharLiteral:
		return TYPE_INT
	case StringLiteral:
		return sema_string_literal_type(s, data)
	case ParenExpr:
		return sema_expr(s, data.inner)
	case IndexExpr:
		return sema_index_expr(s, node, data)
	case CallExpr:
		return sema_call_expr(s, node, data)
	case MemberExpr:
		return sema_member_expr(s, node, data)
	case UnaryExpr:
		return sema_unary_expr(s, node, data)
	case SizeofExpr:
		sema_expr(s, data.operand)
		return TYPE_ULONG
	case SizeofTypeExpr:
		type_id := sema_type_name_type(s, data.type)
		if !type_is_complete(&s.pool.types, type_id) {
			sema_error(s, node, "sizeof of an incomplete type %s", type_string(s, type_id))
		}
		return TYPE_ULONG
	case AlignofExpr:
		return TYPE_ULONG
	case CastExpr:
		return sema_cast_expr(s, node, data)
	case BinaryExpr:
		return sema_binary_expr(s, node, data)
	case AssignExpr:
		return sema_assign_expr(s, node, data)
	case CondExpr:
		return sema_cond_expr(s, node, data)
	case CommaExpr:
		return sema_comma_expr(s, data)
	case CompoundLiteral:
		return sema_type_name_type(s, data.type)
	case GenericExpr:
		return sema_generic_expr(s, node, data)
	}
	return TYPE_NONE
}

// ---------------------------------------------------------------------------
// Primary expressions
// ---------------------------------------------------------------------------

sema_ident_expr :: proc(s: ^Sema, node: NodeId, expression: IdentExpr) -> TypeId {
	name := pool_intern_string(s.pool, expression.name)
	symbol := sema_lookup(s, name)
	if symbol == NO_SYMBOL {
		sema_error(s, node, "'%s' is not declared", expression.name)
		return TYPE_INT
	}
	s.ast.nodes[node].symbol = symbol
	data := s.symbols[symbol]
	#partial switch data.kind {
	case .Typedef:
		sema_error(s, node, "'%s' is a type name, not a value", expression.name)
		return TYPE_INT
	case .Enumerator:
		return TYPE_INT
	}
	return data.type
}

// sema_int_literal_type is the type of an integer constant (6.4.4.1): the first
// type of the list for its base and suffix that can hold the value.
sema_int_literal_type :: proc(literal: IntLiteral) -> TypeId {
	unsigned := literal.suffix == .U || literal.suffix == .UL || literal.suffix == .ULL
	long := literal.suffix == .L || literal.suffix == .UL
	long_long := literal.suffix == .LL || literal.suffix == .ULL
	value := literal.value
	if long_long {
		return unsigned ? TYPE_ULLONG : TYPE_LLONG
	}
	if long {
		return unsigned ? TYPE_ULONG : TYPE_LONG
	}
	// Decimal constants only try the signed types, the others also unsigned.
	if !unsigned && value <= u64(max(i32)) {
		return TYPE_INT
	}
	if literal.base == .Decimal && !unsigned {
		if value <= u64(max(i64)) {
			return TYPE_LONG
		}
		return TYPE_ULLONG
	}
	if !unsigned && value <= u64(max(u32)) {
		return TYPE_UINT
	}
	if value <= u64(max(i64)) {
		return TYPE_LONG
	}
	return TYPE_ULLONG
}

sema_float_literal_type :: proc(literal: FloatLiteral) -> TypeId {
	switch literal.suffix {
	case .F:
		return TYPE_FLOAT
	case .L:
		return TYPE_LDOUBLE
	case .None:
		return TYPE_DOUBLE
	}
	return TYPE_DOUBLE
}

// sema_string_literal_type is an array of the character type of the literal,
// one longer than its text for the terminating NUL.
sema_string_literal_type :: proc(s: ^Sema, literal: StringLiteral) -> TypeId {
	element: TypeId = TYPE_CHAR
	unit := u64(1)
	switch literal.prefix {
	case .None, .Utf8:
		element = TYPE_CHAR
	case .Wide:
		element = TYPE_INT
		unit = 4
	case .Utf16:
		element = TYPE_USHORT
		unit = 2
	case .Utf32:
		element = TYPE_UINT
		unit = 4
	}
	count := u64(len(literal.value)) / unit
	return types_add_array(&s.pool.types, element, count + 1)
}

// ---------------------------------------------------------------------------
// Postfix expressions
// ---------------------------------------------------------------------------

sema_index_expr :: proc(s: ^Sema, node: NodeId, expression: IndexExpr) -> TypeId {
	array := sema_value(s, expression.array)
	index := sema_value(s, expression.index)
	if !type_is_integer(&s.pool.types, type_strip_atomic(&s.pool.types, index)) {
		sema_error(s, expression.index, "an index must be an integer, not %s", type_string(s, index))
	}
	types := &s.pool.types
	#partial switch data in types_get(types, array).data {
	case PointerType:
		return data.pointee
	case ArrayType:
		return data.element
	}
	sema_error(s, node, "this is not an array or a pointer, but %s", type_string(s, array))
	return TYPE_INT
}

sema_call_expr :: proc(s: ^Sema, node: NodeId, expression: CallExpr) -> TypeId {
	callee := sema_value(s, expression.callee)
	types := &s.pool.types
	function: FunctionType
	#partial switch data in types_get(types, callee).data {
	case FunctionType:
		function = data
	case PointerType:
		pointee := types_get(types, data.pointee)
		if inner, ok := pointee.data.(FunctionType); ok {
			function = inner
		} else {
			sema_error(s, node, "this is not a function, but %s", type_string(s, callee))
			return TYPE_INT
		}
	case:
		sema_error(s, node, "this is not a function, but %s", type_string(s, callee))
		return TYPE_INT
	}
	sema_check_arguments(s, node, expression, function)
	return function.result
}

// sema_check_arguments checks the arguments of a call against the parameters of
// the function type.
sema_check_arguments :: proc(s: ^Sema, node: NodeId, call: CallExpr, function: FunctionType) {
	params := types_params(&s.pool.types, function)
	args := ast_list(s.ast, call.args)
	if function.has_prototype {
		if len(args) < len(params) || (len(args) > len(params) && !function.is_variadic) {
			sema_error(s, node, "this function takes %d argument%s, but %d were given", len(params), len(params) == 1 ? "" : "s", len(args))
		}
	}
	for arg, i in args {
		type_id := sema_value(s, arg)
		if i < len(params) && function.has_prototype {
			sema_check_assign(s, arg, params[i], type_id, "argument")
		}
	}
}

sema_member_expr :: proc(s: ^Sema, node: NodeId, expression: MemberExpr) -> TypeId {
	types := &s.pool.types
	object := sema_expr(s, expression.object)
	if expression.is_arrow {
		object = sema_value(s, expression.object)
		pointer, ok := types_get(types, object).data.(PointerType)
		if !ok {
			sema_error(s, expression.object, "'->' needs a pointer to a struct or union, not %s", type_string(s, object))
			return TYPE_INT
		}
		object = pointer.pointee
	}
	record, ok := types_get(types, object).data.(RecordType)
	if !ok {
		sema_error(s, expression.object, "'%s' is not a struct or union member of %s", expression.name, type_string(s, object))
		return TYPE_INT
	}
	name := pool_intern_string(s.pool, expression.name)
	for field in types_fields(types, record) {
		if field.name == name {
			return field.type
		}
	}
	sema_error(s, node, "%s has no member named '%s'", type_string(s, object), expression.name)
	return TYPE_INT
}

// ---------------------------------------------------------------------------
// Unary expressions
// ---------------------------------------------------------------------------

sema_unary_expr :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr) -> TypeId {
	types := &s.pool.types
	operand := sema_expr(s, expression.operand)
	switch expression.op {
	case .AddressOf:
		if !sema_is_lvalue(s, expression.operand) {
			sema_error(s, expression.operand, "the operand of '&' must be an object")
		}
		return types_add_pointer(types, operand)
	case .Deref:
		value := type_decay(types, operand)
		if pointer, ok := types_get(types, value).data.(PointerType); ok {
			return pointer.pointee
		}
		sema_error(s, node, "the operand of '*' must be a pointer, not %s", type_string(s, value))
		return TYPE_INT
	case .Plus, .Minus:
		value := sema_promote(s, expression.operand, operand)
		if !type_is_arithmetic(types, value) {
			sema_error(s, node, "the operand of a unary operator must be arithmetic, not %s", type_string(s, value))
			return TYPE_INT
		}
		return value
	case .BitNot:
		value := sema_promote(s, expression.operand, operand)
		if !type_is_integer(types, value) {
			sema_error(s, node, "the operand of '~' must be an integer, not %s", type_string(s, value))
			return TYPE_INT
		}
		return value
	case .LogicalNot:
		value := sema_value(s, expression.operand)
		if !type_is_scalar(types, value) {
			sema_error(s, node, "the operand of '!' must be a scalar, not %s", type_string(s, value))
		}
		return TYPE_INT
	case .PreIncrement, .PreDecrement, .PostIncrement, .PostDecrement:
		if !sema_is_lvalue(s, expression.operand) {
			sema_error(s, expression.operand, "this must be an object that can be changed")
		}
		value := type_strip_atomic(types, operand)
		if !type_is_arithmetic(types, value) && !type_is_pointer(types, value) {
			sema_error(s, node, "this must be a number or a pointer, not %s", type_string(s, operand))
			return TYPE_INT
		}
		return operand
	}
	return operand
}

// sema_is_lvalue reports whether an expression names an object, which is what
// the left side of an assignment, '&' and '++' need.
sema_is_lvalue :: proc(s: ^Sema, node: NodeId) -> bool {
	if node == NULL_NODE {
		return false
	}
	#partial switch data in s.ast.nodes[node].data {
	case IdentExpr:
		name := pool_intern_string(s.pool, data.name)
		symbol := sema_lookup(s, name)
		if symbol == NO_SYMBOL {
			// The name was already reported; do not add a second error.
			return true
		}
		#partial switch s.symbols[symbol].kind {
		case .Variable, .Parameter:
			return true
		}
		return false
	case IndexExpr:
		return true
	case MemberExpr:
		return sema_is_lvalue(s, data.object)
	case UnaryExpr:
		return data.op == .Deref
	case ParenExpr:
		return sema_is_lvalue(s, data.inner)
	}
	return false
}

// ---------------------------------------------------------------------------
// Casts
// ---------------------------------------------------------------------------

sema_cast_expr :: proc(s: ^Sema, node: NodeId, expression: CastExpr) -> TypeId {
	target := sema_type_name_type(s, expression.type)
	source := sema_value(s, expression.operand)
	if !type_can_cast(&s.pool.types, source, target) {
		sema_error(s, node, "a value of type %s cannot be cast to %s", type_string(s, source), type_string(s, target))
	}
	return target
}

// ---------------------------------------------------------------------------
// Binary expressions
// ---------------------------------------------------------------------------

sema_binary_expr :: proc(s: ^Sema, node: NodeId, expression: BinaryExpr) -> TypeId {
	left := sema_value(s, expression.left)
	right := sema_value(s, expression.right)
	types := &s.pool.types
	#partial switch expression.op {
	case .ShiftLeft, .ShiftRight:
		if !type_is_integer(types, sema_promote(s, expression.left, left)) || !type_is_integer(types, sema_promote(s, expression.right, right)) {
			sema_error(s, node, "the operands of a shift must be integers")
			return TYPE_INT
		}
		return sema_promote(s, expression.left, left)
	case .LogicalAnd, .LogicalOr:
		if !type_is_scalar(types, left) || !type_is_scalar(types, right) {
			sema_error(s, node, "the operands of a logical operator must be scalars")
		}
		return TYPE_INT
	case .Less, .Greater, .LessEqual, .GreaterEqual, .Equal, .NotEqual:
		sema_check_comparison(s, node, expression.left, expression.right, left, right)
		return TYPE_INT
	case .Add, .Sub:
		return sema_additive(s, node, expression.op, left, right)
	case .Mul, .Div:
		return sema_arithmetic(s, node, left, right)
	case .Mod:
		value := sema_arithmetic(s, node, left, right)
		if !type_is_integer(types, value) {
			sema_error(s, node, "the operands of '%' must be integers, not %s", type_string(s, value))
			return TYPE_INT
		}
		return value
	case .BitAnd, .BitOr, .BitXor:
		value := sema_arithmetic(s, node, left, right)
		if !type_is_integer(types, value) {
			sema_error(s, node, "the operands of a bit operator must be integers, not %s", type_string(s, value))
			return TYPE_INT
		}
		return value
	}
	return TYPE_INT
}

// sema_arithmetic applies the usual arithmetic conversions to two operands and
// reports operands that are not arithmetic.
sema_arithmetic :: proc(s: ^Sema, node: NodeId, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	if !type_is_arithmetic(types, left) || !type_is_arithmetic(types, right) {
		sema_error(s, node, "both operands must be numbers, not %s and %s", type_string(s, left), type_string(s, right))
		return TYPE_INT
	}
	return sema_usual_arithmetic(s, left, right)
}

// sema_additive is the type of a '+' or a '-', which may also be pointer
// arithmetic (6.5.6).
sema_additive :: proc(s: ^Sema, node: NodeId, op: BinaryOp, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	left_pointer := type_is_pointer(types, left)
	right_pointer := type_is_pointer(types, right)
	if op == .Add {
		if left_pointer && type_is_integer(types, right) {
			return left
		}
		if right_pointer && type_is_integer(types, left) {
			return right
		}
	} else {
		if left_pointer && right_pointer {
			return TYPE_LONG
		}
		if left_pointer && type_is_integer(types, right) {
			return left
		}
	}
	return sema_arithmetic(s, node, left, right)
}

// sema_check_comparison checks the operands of a comparison: two numbers, two
// compatible pointers, or a pointer and a null constant.
sema_check_comparison :: proc(s: ^Sema, node, left_node, right_node: NodeId, left, right: TypeId) {
	types := &s.pool.types
	if type_is_arithmetic(types, left) && type_is_arithmetic(types, right) {
		return
	}
	if type_is_pointer(types, left) && type_is_pointer(types, right) {
		return
	}
	if type_is_pointer(types, left) && sema_is_null_constant(s, right_node, right) {
		return
	}
	if type_is_pointer(types, right) && sema_is_null_constant(s, left_node, left) {
		return
	}
	sema_error(s, node, "these values cannot be compared: %s and %s", type_string(s, left), type_string(s, right))
}

// ---------------------------------------------------------------------------
// Assignment, conditional and comma expressions
// ---------------------------------------------------------------------------

sema_assign_expr :: proc(s: ^Sema, node: NodeId, expression: AssignExpr) -> TypeId {
	target := sema_expr(s, expression.target)
	value := sema_value(s, expression.value)
	if !sema_is_lvalue(s, expression.target) {
		sema_error(s, expression.target, "the left side of an assignment must be an object")
	}
	if expression.op != .Assign {
		return sema_compound_assign(s, node, expression, target, value)
	}
	sema_check_assign(s, expression.value, target, value, "assignment")
	return type_unqualified(s, target)
}

// sema_compound_assign checks "a op= b", where op applies to both operands.
sema_compound_assign :: proc(s: ^Sema, node: NodeId, expression: AssignExpr, target, value: TypeId) -> TypeId {
	types := &s.pool.types
	#partial switch expression.op {
	case .ShiftLeftAssign, .ShiftRightAssign:
		if !type_is_integer(types, target) || !type_is_integer(types, value) {
			sema_error(s, node, "the operands of a shift must be integers")
		}
	case .AddAssign, .SubAssign:
		if !type_is_arithmetic(types, target) && !type_is_pointer(types, target) {
			sema_error(s, node, "this operator needs a number or a pointer, not %s", type_string(s, target))
		}
	case:
		if !type_is_arithmetic(types, target) || !type_is_arithmetic(types, value) {
			sema_error(s, node, "both operands must be numbers, not %s and %s", type_string(s, target), type_string(s, value))
		}
	}
	return type_unqualified(s, target)
}

sema_cond_expr :: proc(s: ^Sema, node: NodeId, expression: CondExpr) -> TypeId {
	cond := sema_value(s, expression.cond)
	types := &s.pool.types
	if !type_is_scalar(types, cond) {
		sema_error(s, expression.cond, "the condition must be a scalar, not %s", type_string(s, cond))
	}
	then_type := sema_value(s, expression.then_expr)
	else_type := sema_value(s, expression.else_expr)
	if type_is_arithmetic(types, then_type) && type_is_arithmetic(types, else_type) {
		return sema_usual_arithmetic(s, then_type, else_type)
	}
	if type_is_pointer(types, then_type) && type_is_pointer(types, else_type) {
		return then_type
	}
	if type_is_void(&s.pool.types, then_type) && type_is_void(&s.pool.types, else_type) {
		return TYPE_VOID
	}
	if type_same_unqualified(types, then_type, else_type) {
		return type_unqualified(s, then_type)
	}
	sema_error(s, node, "the two results of '?:' have different types: %s and %s", type_string(s, then_type), type_string(s, else_type))
	return then_type
}

sema_comma_expr :: proc(s: ^Sema, expression: CommaExpr) -> TypeId {
	type_id := TYPE_VOID
	for item in ast_list(s.ast, expression.exprs) {
		type_id = sema_expr(s, item)
	}
	return type_id
}

// sema_generic_expr picks the association of _Generic whose type matches the
// controlling expression. Only the chosen one is typed, so later phases find it
// as the association with a type.
sema_generic_expr :: proc(s: ^Sema, node: NodeId, expression: GenericExpr) -> TypeId {
	control := sema_expr(s, expression.controlling)
	default: NodeId = NULL_NODE
	for association in ast_list(s.ast, expression.associations) {
		data := s.ast.nodes[association].data.(GenericAssoc)
		if data.type == NULL_NODE {
			default = association
			continue
		}
		if type_same_unqualified(&s.pool.types, sema_type_name_type(s, data.type), control) {
			return sema_expr(s, data.value)
		}
	}
	if default != NULL_NODE {
		return sema_expr(s, s.ast.nodes[default].data.(GenericAssoc).value)
	}
	sema_error(s, node, "_Generic has no association for %s", type_string(s, control))
	return TYPE_INT
}
