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
	#partial switch data in types_get(types, left).data {
	case ComplexType:
		return left
	}
	#partial switch data in types_get(types, right).data {
	case ComplexType:
		return right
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
	kind := FloatKind.Double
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
	// The signed type is wider, so it can hold every value of the unsigned one.
	return signed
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
	#partial switch data in s.ast.nodes[node].data {
	case IntLiteral:
		return i64(data.value), true
	case CharLiteral:
		return i64(data.value), true
	case IdentExpr:
		name := pool_intern_string(s.pool, data.name)
		symbol := sema_lookup(s, name)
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
	case SizeofTypeExpr:
		return i64(type_size(&s.pool.types, sema_type_name_type(s, data.type))), true
	case SizeofExpr:
		return i64(type_size(&s.pool.types, s.ast.nodes[data.operand].type)), true
	case AlignofExpr:
		return i64(type_align(&s.pool.types, sema_type_name_type(s, data.type))), true
	}
	return 0, false
}

@(private = "file")
sema_constant_unary :: proc(s: ^Sema, expression: UnaryExpr) -> (i64, bool) {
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

@(private = "file")
sema_constant_binary :: proc(s: ^Sema, expression: BinaryExpr) -> (i64, bool) {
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
	return constant_apply(expression.op, left, right)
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
	operand, ok := sema_constant(s, expression.operand)
	if !ok {
		return 0, false
	}
	target := sema_type_name_type(s, expression.type)
	if !type_is_integer(&s.pool.types, target) {
		return 0, false
	}
	return truncate_to_type(s, operand, target), true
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

// sema_complete_array gives an array of unknown size the size of the
// initializer that follows it.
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
	count := u64(0)
	for item in ast_list(s.ast, init_list.items) {
		index := sema_init_item_index(s, item, count)
		count = max(count, index + 1)
	}
	return types_add_array(&s.pool.types, array.element, count)
}

// sema_init_item_index is the position an item of an initializer list fills,
// taking its designators into account.
@(private = "file")
sema_init_item_index :: proc(s: ^Sema, item: NodeId, position: u64) -> u64 {
	data := s.ast.nodes[item].data.(InitItem)
	designators := ast_list(s.ast, data.designators)
	if len(designators) == 0 {
		return position
	}
	first := s.ast.nodes[designators[0]].data.(IndexDesignator)
	index, ok := sema_constant(s, first.index)
	if !ok || index < 0 {
		return position
	}
	return u64(index)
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
	case IntLiteral, CharLiteral, FloatLiteral, StringLiteral, SizeofExpr, SizeofTypeExpr, AlignofExpr:
		return true
	case InitList:
		for item in ast_list(s.ast, data.items) {
			if !sema_constant_initializer(s, s.ast.nodes[item].data.(InitItem).value) {
				return false
			}
		}
		return true
	case UnaryExpr:
		if data.op == .AddressOf {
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
	init_list, is_list := s.ast.nodes[init].data.(InitList)
	if !is_list {
		if literal, is_literal := s.ast.nodes[init].data.(StringLiteral); is_literal {
			if array, is_array := types_get(&s.pool.types, type_strip_atomic(&s.pool.types, type_id)).data.(ArrayType); is_array {
				sema_init_string(s, array, literal, init)
				return
			}
		}
		value := sema_value(s, init)
		sema_check_assign(s, init, type_id, value, "initializer")
		return
	}
	types := &s.pool.types
	if len(ast_list(s.ast, init_list.items)) == 0 {
		// An empty initializer list is not C11: a braced list has at least one
		// expression in it (6.7.8p1).
		sema_error(s, init, "an initializer list needs at least one value")
		return
	}
	if literal, is_string := sema_braced_string(s, init_list); is_string {
		if array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType); is_array {
			sema_init_string(s, array, literal, init)
			return
		}
	}
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		sema_init_array(s, type_id, data, init_list)
	case RecordType:
		sema_init_record(s, type_id, data, init_list)
	case:
		// A scalar in braces: int x = {1};
		items := ast_list(s.ast, init_list.items)
		if len(items) > 1 {
			sema_error(s, init, "too many values for %s", type_string(s, type_id))
		}
		for item in items {
			sema_init_value(s, type_id, s.ast.nodes[item].data.(InitItem).value)
		}
	}
}

// sema_braced_string is the string literal of a list that holds one, as in
// "char s[3] = {\"ab\"}" (6.7.8p14).
sema_braced_string :: proc(s: ^Sema, init: InitList) -> (literal: StringLiteral, ok: bool) {
	items := ast_list(s.ast, init.items)
	if len(items) != 1 {
		return {}, false
	}
	item := s.ast.nodes[items[0]].data.(InitItem)
	if len(ast_list(s.ast, item.designators)) != 0 {
		return {}, false
	}
	return s.ast.nodes[item.value].data.(StringLiteral)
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
		sema_error(s, init, "the array holds %d characters and this string has %d", array.count, len(literal.value))
	}
}

@(private = "file")
sema_init_array :: proc(s: ^Sema, type_id: TypeId, array: ArrayType, init: InitList) {
	if sema_init_has_designators(s, init) {
		sema_init_array_designated(s, type_id, array, init)
		return
	}
	cursor := 0
	sema_init_aggregate(s, type_id, init, &cursor)
}

// sema_init_array_designated checks a list whose items carry designators, one at a
// time, each against the type its chain ends at.
@(private = "file")
sema_init_array_designated :: proc(s: ^Sema, type_id: TypeId, array: ArrayType, init: InitList) {
	position := u64(0)
	for item in ast_list(s.ast, init.items) {
		data := s.ast.nodes[item].data.(InitItem)
		position = sema_init_item_index(s, item, position)
		if array.kind == .Fixed && position >= array.count {
			sema_error(s, item, "this array has only %d elements", array.count)
			return
		}
		if len(ast_list(s.ast, data.designators)) > 0 {
			sema_init_designator_chain(s, type_id, item, data.value)
			position += 1
			continue
		}
		sema_init_value(s, array.element, data.value)
		position += 1
	}
}

// sema_init_has_designators says whether any item of a list carries a designator.
@(private = "file")
sema_init_has_designators :: proc(s: ^Sema, init: InitList) -> bool {
	for item in ast_list(s.ast, init.items) {
		if len(ast_list(s.ast, s.ast.nodes[item].data.(InitItem).designators)) > 0 {
			return true
		}
	}
	return false
}

// sema_init_aggregate checks a list against an aggregate, taking as many items as
// the aggregate needs. Braces left out of a nested aggregate are handled here: an
// item that is not a list fills the first scalar the nested aggregate needs, and the
// items after it fill the rest (6.7.8p20).
sema_init_aggregate :: proc(s: ^Sema, type_id: TypeId, init: InitList, cursor: ^int) {
	types := &s.pool.types
	items := ast_list(s.ast, init.items)
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		count := data.count
		if data.kind != .Fixed {
			count = u64(len(items))
		}
		for index in u64(0) ..< count {
			if cursor^ >= len(items) {
				return
			}
			sema_init_element(s, data.element, init, cursor)
		}
	case RecordType:
		for field in types_fields(types, data) {
			if cursor^ >= len(items) {
				return
			}
			sema_init_element(s, field.type, init, cursor)
		}
	}
}

// sema_init_element checks the item at the cursor against one element of an
// aggregate: one item for a scalar, and as many as it needs for a nested aggregate.
sema_init_element :: proc(s: ^Sema, type_id: TypeId, init: InitList, cursor: ^int) {
	items := ast_list(s.ast, init.items)
	value := s.ast.nodes[items[cursor^]].data.(InitItem).value
	if _, is_list := s.ast.nodes[value].data.(InitList); is_list {
		sema_init_value(s, type_id, value)
		cursor^ += 1
		return
	}
	// A string literal fills an array of char whole, even with the braces left off
	// (6.7.8p14, p20).
	if _, is_string := s.ast.nodes[value].data.(StringLiteral); is_string && sema_is_char_array(s, type_id) {
		sema_init_value(s, type_id, value)
		cursor^ += 1
		return
	}
	if sema_is_aggregate(s, type_id) {
		sema_init_aggregate(s, type_id, init, cursor)
		return
	}
	sema_init_value(s, type_id, value)
	cursor^ += 1
}

// sema_is_char_array says whether a type is an array whose elements are one byte
// wide, which is what a string literal fills.
sema_is_char_array :: proc(s: ^Sema, type_id: TypeId) -> bool {
	types := &s.pool.types
	array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
	return is_array && type_size(types, array.element) == 1
}

// sema_is_aggregate says whether a type is an array or a record, which is what a
// list can leave braces off.
sema_is_aggregate :: proc(s: ^Sema, type_id: TypeId) -> bool {
	types := &s.pool.types
	#partial switch _ in types_get(types, type_strip_atomic(types, type_id)).data {
	case ArrayType, RecordType:
		return true
	}
	return false
}

// sema_init_designator_chain checks the value of an item against the type its whole
// chain of designators ends at, starting from the aggregate being initialized: in
// "[1][0] = 5" the 5 is checked against an element of an element (6.7.8).
sema_init_designator_chain :: proc(s: ^Sema, type_id: TypeId, item: NodeId, value: NodeId) {
	current := type_id
	for designator in ast_list(s.ast, s.ast.nodes[item].data.(InitItem).designators) {
		next, ok := sema_designated_member(s, current, designator, item)
		if !ok {
			return
		}
		current = next
	}
	sema_init_value(s, current, value)
}

@(private = "file")
sema_init_record :: proc(s: ^Sema, type_id: TypeId, record: RecordType, init: InitList) {
	if !sema_init_has_designators(s, init) {
		cursor := 0
		sema_init_aggregate(s, type_id, init, &cursor)
		return
	}
	fields := types_fields(&s.pool.types, record)
	position := 0
	for item in ast_list(s.ast, init.items) {
		data := s.ast.nodes[item].data.(InitItem)
		position = sema_init_item_field(s, fields, item, position)
		if position >= len(fields) {
			sema_error(s, item, "%s has only %d member%s", type_string(s, type_id), len(fields), len(fields) == 1 ? "" : "s")
			return
		}
		if len(ast_list(s.ast, data.designators)) > 0 {
			sema_init_designator_chain(s, type_id, item, data.value)
			position += 1
			continue
		}
		sema_init_value(s, fields[position].type, data.value)
		position += 1
	}
}

// sema_init_designated_value checks the value of an initializer item against the
// type its designators end at. The first designator already picked the member, so
// the rest of the chain is followed here: in ".in.b = 8" the 8 is checked against
// the type of b, not against the type of in (6.7.8).
@(private = "file")
sema_init_designated_value :: proc(s: ^Sema, type_id: TypeId, item: NodeId, value: NodeId) {
	designators := ast_list(s.ast, s.ast.nodes[item].data.(InitItem).designators)
	if len(designators) <= 1 {
		sema_init_value(s, type_id, value)
		return
	}
	current := type_id
	for designator in designators[1:] {
		next, ok := sema_designated_member(s, current, designator, item)
		if !ok {
			return
		}
		current = next
	}
	sema_init_value(s, current, value)
}

// sema_designated_member is the type a designator picks inside a type, and it
// reports a designator that names nothing there.
@(private = "file")
sema_designated_member :: proc(s: ^Sema, type_id: TypeId, designator: NodeId, item: NodeId) -> (TypeId, bool) {
	types := &s.pool.types
	#partial switch data in s.ast.nodes[designator].data {
	case FieldDesignator:
		record, ok := types_get(types, type_id).data.(RecordType)
		if !ok {
			sema_error(s, item, "'%s' is not a member of %s", data.name, type_string(s, type_id))
			return TYPE_INT, false
		}
		name := pool_intern_string(s.pool, data.name)
		for field in types_fields(types, record) {
			if field.name == name {
				return field.type, true
			}
		}
		sema_error(s, item, "there is no member named '%s'", data.name)
		return TYPE_INT, false
	case IndexDesignator:
		array, ok := types_get(types, type_id).data.(ArrayType)
		if !ok {
			sema_error(s, item, "an index designator needs an array, not %s", type_string(s, type_id))
			return TYPE_INT, false
		}
		return array.element, true
	}
	return type_id, true
}

// sema_init_item_field is the member an item of an initializer list fills,
// taking its designator into account.
@(private = "file")
sema_init_item_field :: proc(s: ^Sema, fields: []RecordField, item: NodeId, position: int) -> int {
	designators := ast_list(s.ast, s.ast.nodes[item].data.(InitItem).designators)
	if len(designators) == 0 {
		return position
	}
	#partial switch data in s.ast.nodes[designators[0]].data {
	case FieldDesignator:
		name := pool_intern_string(s.pool, data.name)
		for field, i in fields {
			if field.name == name {
				return i
			}
		}
		sema_error(s, item, "there is no member named '%s'", data.name)
	}
	return position
}
