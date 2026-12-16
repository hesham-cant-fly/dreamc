package main

import "core:math"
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
	type_id := sema_expr(s, node)
	// An array becomes a pointer to its first element here, which is its address,
	// and an object declared register has none to give. Indexing it does not come
	// through here, so "a[0]" of a register array is still allowed (6.5.3.2p1).
	if type_is_array(&s.pool.types, type_id) && sema_is_register_object(s, node) {
		sema_error(s, node, "the address of an object declared register cannot be taken")
	}
	return type_decay(&s.pool.types, type_id)
}

sema_expr_kind :: proc(s: ^Sema, node: NodeId) -> TypeId {
	#partial switch data in s.ast.nodes[node].data {
	case IdentExpr:
		return sema_ident_expr(s, node, data)
	case IntLiteral:
		return sema_int_literal_type(data)
	case FloatLiteral:
		sema_float_range_warning(s, node, data)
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
		return sema_sizeof_expr(s, data)
	case SizeofTypeExpr:
		return sema_sizeof_type_expr(s, node, data)
	case AlignofExpr:
		// The type name is checked here, while the function is in scope, so that a
		// bound naming an object inside the function is found; the alignment itself
		// is a number the code generator reads from the type.
		sema_type_name_type(s, data.type)
		return TYPE_ULONG
	case VaStartExpr:
		sema_expr(s, data.ap)
		return TYPE_VOID
	case VaEndExpr:
		sema_expr(s, data.ap)
		return TYPE_VOID
	case TypesCompatibleExpr:
		// The two types are compared here, while their names are in scope, and the
		// answer is the constant 1 or 0 (7.1.4p1).
		first := sema_type_name_type(s, data.first)
		second := sema_type_name_type(s, data.second)
		same := types_unqualified(&s.pool.types, first) == types_unqualified(&s.pool.types, second)
		s.ast.nodes[node].data = NodeData(IntLiteral{value = same ? 1 : 0, base = .Decimal, suffix = .None})
		return TYPE_INT
	case OffsetOfExpr:
		return sema_offsetof_expr(s, node, data)
	case VaArgExpr:
		sema_expr(s, data.ap)
		return sema_type_name_type(s, data.type)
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
		// A compound literal of unknown array size takes the size of its
		// initializer, as any array with one does (6.7.9p22). The initializer is
		// checked against that type as the initializer of an object of it is
		// (6.5.2.5), which is what gives every value in it a type.
		literal_type := sema_complete_array(s, sema_type_name_type(s, data.type), data.init)
		sema_init_value(s, literal_type, data.init)
		return literal_type
	case GenericExpr:
		return sema_generic_expr(s, node, data)
	}
	return TYPE_NONE
}

// sema_sizeof_expr checks the operand of sizeof, which is not evaluated.
@(private = "file")
sema_sizeof_expr :: proc(s: ^Sema, expression: SizeofExpr) -> TypeId {
	type_id := sema_expr(s, expression.operand)
	// A function has no size, and sizeof of one is an error (6.5.3.4).
	if _, is_function := types_get(&s.pool.types, type_strip_atomic(&s.pool.types, type_id)).data.(FunctionType); is_function {
		sema_error(s, expression.operand, "sizeof of a function")
	}
	return TYPE_ULONG
}

// sema_sizeof_type_expr checks that the type of sizeof is complete.
@(private = "file")
sema_sizeof_type_expr :: proc(s: ^Sema, node: NodeId, expression: SizeofTypeExpr) -> TypeId {
	type_id := sema_type_name_type(s, expression.type)
	if !type_is_complete(&s.pool.types, type_id) {
		sema_error(s, node, "sizeof of an incomplete type %s", type_string(s, type_id))
	}
	return TYPE_ULONG
}

// memory_builtin reads the name of a memory builtin.
@(private = "file")
memory_builtin :: proc(name: string) -> (kind: MemoryBuiltin, ok: bool) {
	switch name {
	case "__builtin_memcpy":
		return .Memcpy, true
	case "__builtin_memmove":
		return .Memmove, true
	case "__builtin_memset":
		return .Memset, true
	}
	return .Memcpy, false
}

// sema_memory_builtin_call is one of the copies a header asks the compiler for: each
// takes three arguments, and the value is the address of the object written (7.24.1).
@(private = "file")
sema_memory_builtin_call :: proc(s: ^Sema, node: NodeId, kind: MemoryBuiltin, args: []NodeId) -> TypeId {
	types := &s.pool.types
	if len(args) != 3 {
		sema_error(s, node, "this builtin takes three arguments")
		return types_add_pointer(types, TYPE_VOID)
	}
	to := sema_expr(s, args[0])
	sema_expr(s, args[1])
	count := sema_expr(s, args[2])
	if count != TYPE_NONE && !type_is_integer(types, count) {
		sema_error(s, args[2], "the count of a copy is not an integer")
	}
	s.ast.nodes[node].data = NodeData(MemoryBuiltinExpr{kind = kind, to = args[0], from = args[1], count = args[2]})
	if to != TYPE_NONE {
		return to
	}
	return types_add_pointer(types, TYPE_VOID)
}

// BitBuiltinName is what the name of a bit builtin says: which one it is, how wide
// the word it works on is, and what it gives back.
BitBuiltinName :: struct {
	kind:   BitBuiltin,
	width:  int,
	result: TypeId,
}

// bit_builtin reads the name of a bit builtin. The width is the one the name asks
// for: __builtin_clz works on an unsigned int, and the l and ll forms on a long and
// a long long, which are eight bytes here (7.1.4p1).
@(private = "file")
bit_builtin :: proc(name: string) -> (found: BitBuiltinName, ok: bool) {
	switch name {
	case "__builtin_bswap16":
		return {kind = .Bswap, width = 2, result = TYPE_USHORT}, true
	case "__builtin_bswap32":
		return {kind = .Bswap, width = 4, result = TYPE_UINT}, true
	case "__builtin_bswap64":
		// The fixed width type, which is uint64_t: unsigned long where a long is
		// eight bytes, and unsigned long long only where it is not.
		return {kind = .Bswap, width = 8, result = TYPE_ULONG}, true
	case "__builtin_clz":
		return {kind = .Clz, width = 4, result = TYPE_INT}, true
	case "__builtin_clzl", "__builtin_clzll":
		return {kind = .Clz, width = 8, result = TYPE_INT}, true
	case "__builtin_ctz":
		return {kind = .Ctz, width = 4, result = TYPE_INT}, true
	case "__builtin_ctzl", "__builtin_ctzll":
		return {kind = .Ctz, width = 8, result = TYPE_INT}, true
	case "__builtin_ffs":
		return {kind = .Ffs, width = 4, result = TYPE_INT}, true
	case "__builtin_ffsl", "__builtin_ffsll":
		return {kind = .Ffs, width = 8, result = TYPE_INT}, true
	case "__builtin_popcount":
		return {kind = .Popcount, width = 4, result = TYPE_INT}, true
	case "__builtin_popcountl", "__builtin_popcountll":
		return {kind = .Popcount, width = 8, result = TYPE_INT}, true
	}
	return {}, false
}

// sema_bit_builtin_call is one of the bit builtins: the operand is a number, and
// the node becomes the builtin itself, which each backend has an instruction for.
@(private = "file")
sema_bit_builtin_call :: proc(s: ^Sema, node: NodeId, bit: BitBuiltinName, args: []NodeId) -> TypeId {
	if len(args) != 1 {
		sema_error(s, node, "this builtin takes one number")
		return bit.result
	}
	operand := sema_expr(s, args[0])
	if operand != TYPE_NONE && !type_is_integer(&s.pool.types, operand) {
		sema_error(s, args[0], "a bit builtin works on an integer, not on %s", type_string(s, operand))
		return bit.result
	}
	s.ast.nodes[node].data = NodeData(BitBuiltinExpr{kind = bit.kind, width = bit.width, operand = args[0]})
	return bit.result
}

// type_of_wider_float is the kind of floating point number two of them convert to
// (6.3.1.8).
@(private = "file")
type_of_wider_float :: proc(types: ^Types, left, right: TypeId) -> TypeId {
	if left == TYPE_NONE || right == TYPE_NONE {
		return TYPE_DOUBLE
	}
	if left == TYPE_LDOUBLE || right == TYPE_LDOUBLE {
		return TYPE_LDOUBLE
	}
	if left == TYPE_DOUBLE || right == TYPE_DOUBLE {
		return TYPE_DOUBLE
	}
	return TYPE_FLOAT
}

// complex_of_type is the complex kind of a floating point kind.
@(private = "file")
complex_of_type :: proc(type_id: TypeId) -> TypeId {
	switch type_id {
	case TYPE_FLOAT:
		return TYPE_COMPLEX_FLOAT
	case TYPE_LDOUBLE:
		return TYPE_COMPLEX_LDOUBLE
	}
	return TYPE_COMPLEX_DOUBLE
}

// sema_float_range_warning says when a floating point constant is too large for the
// type it is written in. gcc warns that the constant exceeds the range and takes the
// infinity it rounds to, rather than refusing the program, and <math.h> leans on
// that: it writes INFINITY as 1e5000f when it has no builtin to ask for one
// (6.4.4.2p5).
@(private = "file")
sema_float_range_warning :: proc(s: ^Sema, node: NodeId, literal: FloatLiteral) {
	if literal.has_value {
		return
	}
	value, ok := float_literal_value(literal)
	if !ok || !math.is_inf(value) {
		return
	}
	diag_warning(
		s.diags,
		ast_span(s.ast, node),
		"the floating constant %s exceeds the range of its type, and is the infinity it rounds to",
		literal.text,
	)
}

// sema_float_constant_call is the infinity or the NaN a builtin names, as a
// constant of the type the name asks for: __builtin_inff is the infinity of a float,
// __builtin_inf of a double, __builtin_infl of a long double.
@(private = "file")
sema_float_constant_call :: proc(s: ^Sema, node: NodeId, name: string, args: []NodeId) -> TypeId {
	type_id := TYPE_DOUBLE
	if strings.has_suffix(name, "f") {
		type_id = TYPE_FLOAT
	} else if strings.has_suffix(name, "l") {
		type_id = TYPE_LDOUBLE
	}
	is_nan := strings.has_prefix(name, "__builtin_nan")
	if is_nan {
		// The NaN family takes the payload of the NaN as a string, and every header
		// writes it empty; a payload that is not empty is reported rather than read
		// wrong.
		payload := ""
		if len(args) == 1 {
			literal, is_string := s.ast.nodes[args[0]].data.(StringLiteral)
			if !is_string {
				sema_error(s, node, "%s takes the payload of the NaN as a string", name)
				return type_id
			}
			payload = literal.value
		} else if len(args) != 0 {
			sema_error(s, node, "%s takes the payload of the NaN as a string", name)
			return type_id
		}
		if payload != "" {
			sema_error(s, node, "only the empty payload of a NaN is read, as in %s(\"\")", name)
			return type_id
		}
	}
	if !is_nan && len(args) != 0 {
		sema_error(s, node, "%s takes no arguments", name)
		return type_id
	}
	bits := u64(0x7FF0000000000000) // an infinity
	if is_nan {
		bits = 0x7FF8000000000000 // the quiet NaN
	}
	s.ast.nodes[node].data = NodeData(FloatLiteral{value = transmute(f64)bits, has_value = true})
	return type_id
}

// sema_offsetof_expr is the offset of a member, which is a constant of the layout:
// the node becomes the number it stands for, so everything after this sees an
// integer constant expression (6.6, 7.17).
@(private = "file")
sema_offsetof_expr :: proc(s: ^Sema, node: NodeId, expression: OffsetOfExpr) -> TypeId {
	offset, ok := offsetof_value(s, node, expression)
	if !ok {
		return TYPE_ULONG
	}
	s.ast.nodes[node].data = NodeData(IntLiteral{value = offset, base = .Decimal, suffix = .None})
	return TYPE_ULONG
}

// offsetof_value is the distance in bytes from the start of a type to the member a
// designator names.
offsetof_value :: proc(s: ^Sema, node: NodeId, expression: OffsetOfExpr) -> (offset: u64, ok: bool) {
	type_id := sema_type_name_type(s, expression.type)
	offset, _, ok = offsetof_walk(s, node, type_id, expression.designator)
	return offset, ok
}

// offsetof_walk adds up the fields and elements a designator names, and gives the
// type the walk ends in.
@(private = "file")
offsetof_walk :: proc(s: ^Sema, node: NodeId, type_id: TypeId, designator: NodeId) -> (offset: u64, type: TypeId, ok: bool) {
	#partial switch data in s.ast.nodes[designator].data {
	case IdentExpr:
		return offsetof_field(s, node, type_id, data.name)
	case MemberExpr:
		if data.is_arrow {
			sema_error(s, node, "__builtin_offsetof reaches a member with '.', not '->'")
			return 0, TYPE_NONE, false
		}
		base, base_type, base_ok := offsetof_walk(s, node, type_id, data.object)
		if !base_ok {
			return 0, TYPE_NONE, false
		}
		field, field_type, field_ok := offsetof_field(s, node, base_type, data.name)
		return base + field, field_type, field_ok
	case IndexExpr:
		base, base_type, base_ok := offsetof_walk(s, node, type_id, data.array)
		if !base_ok {
			return 0, TYPE_NONE, false
		}
		return offsetof_element(s, node, base, base_type, data.index)
	}
	sema_error(s, node, "__builtin_offsetof takes a member name")
	return 0, TYPE_NONE, false
}

// offsetof_field is the distance to one member of a record, and the type it has.
@(private = "file")
offsetof_field :: proc(s: ^Sema, node: NodeId, type_id: TypeId, name: string) -> (offset: u64, type: TypeId, ok: bool) {
	types := &s.pool.types
	record, is_record := types_get(types, type_strip_atomic(types, type_id)).data.(RecordType)
	if !is_record {
		sema_error(s, node, "__builtin_offsetof walks into %s, which is not a struct or a union", type_string(s, type_id))
		return 0, TYPE_NONE, false
	}
	key := pool_intern_string(s.pool, name)
	field, found := record_member(types, record, key)
	if !found {
		sema_error(s, node, "%s has no member named '%s'", type_string(s, type_id), name)
		return 0, TYPE_NONE, false
	}
	if field.bit_width >= 0 {
		sema_error(s, node, "the bit-field '%s' has no offset of its own", name)
		return 0, TYPE_NONE, false
	}
	path := make([dynamic]int, context.temp_allocator)
	defer delete(path)
	if !record_field_path(types, record, key, &path) {
		return 0, TYPE_NONE, false
	}
	return record_field_offset(types, record, path[:]), field.type, true
}

// offsetof_element is the distance to one element of an array, and the type it has.
@(private = "file")
offsetof_element :: proc(s: ^Sema, node: NodeId, base: u64, type_id: TypeId, index_node: NodeId) -> (offset: u64, type: TypeId, ok: bool) {
	types := &s.pool.types
	array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
	if !is_array {
		sema_error(s, node, "__builtin_offsetof indexes %s, which is not an array", type_string(s, type_id))
		return 0, TYPE_NONE, false
	}
	index, constant := sema_constant(s, index_node)
	if !constant {
		sema_error(s, node, "the index in __builtin_offsetof must be a constant")
		return 0, TYPE_NONE, false
	}
	if index < 0 || (array.kind == .Fixed && u64(index) >= array.count) {
		sema_error(s, node, "the index %d is outside the array", index)
		return 0, TYPE_NONE, false
	}
	return base + u64(index) * type_size(types, array.element), array.element, true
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
	// A constant takes the first type of its list that can hold it (6.4.4.1). A
	// decimal one only tries the signed types; one written in octal or hexadecimal
	// tries the unsigned ones too.
	decimal := literal.base == .Decimal
	value := literal.value
	fits_int := value <= u64(max(i32))
	fits_uint := value <= u64(max(u32))
	fits_long := value <= u64(max(i64))
	#partial switch literal.suffix {
	case .U:
		if fits_uint {
			return TYPE_UINT
		}
		return fits_long ? TYPE_ULONG : TYPE_ULLONG
	case .L:
		if fits_long {
			return TYPE_LONG
		}
		if !decimal && value <= u64(max(u64)) {
			return TYPE_ULONG
		}
		return TYPE_ULLONG
	case .UL:
		return fits_long ? TYPE_ULONG : TYPE_ULLONG
	case .LL:
		if fits_long {
			return TYPE_LLONG
		}
		return TYPE_ULLONG
	case .ULL:
		return TYPE_ULLONG
	}
	if fits_int {
		return TYPE_INT
	}
	if !decimal && fits_uint {
		return TYPE_UINT
	}
	if fits_long {
		return TYPE_LONG
	}
	return TYPE_ULLONG
}

sema_float_literal_type :: proc(literal: FloatLiteral) -> TypeId {
	// An imaginary constant has the imaginary type of its precision, and this
	// compiler has no imaginary types, so it has the complex one with a real part
	// of zero, which is what gcc does with the same constant (6.4.4.2p4, 6.2.5p13).
	if literal.imaginary {
		switch literal.suffix {
		case .F:
			return TYPE_COMPLEX_FLOAT
		case .L:
			return TYPE_COMPLEX_LDOUBLE
		case .None:
			return TYPE_COMPLEX_DOUBLE
		}
		return TYPE_COMPLEX_DOUBLE
	}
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
	// The base is checked without the decay an array takes on elsewhere: indexing a
	// register array needs no address of it as a value, and C allows it (6.5.2.1,
	// 6.5.3.2p1).
	array := type_decay(&s.pool.types, sema_expr(s, expression.array))
	index := sema_value(s, expression.index)
	// "a[1]" and "1[a]" are the same expression: one of the two is the array and
	// the other the index, whichever way round they were written (6.5.2.1).
	if !type_is_integer(&s.pool.types, type_strip_atomic(&s.pool.types, index)) && type_is_integer(&s.pool.types, type_strip_atomic(&s.pool.types, array)) {
		// The tree is turned the way round the operator means, so that code
		// generation only ever sees the array on the left.
		s.ast.nodes[node].data = IndexExpr{array = expression.index, index = expression.array}
		array, index = index, array
	}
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
	if result, handled := sema_builtin_call(s, node, expression); handled {
		return result
	}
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

// sema_builtin_call checks the calls this compiler provides itself, because there
// is no <stdatomic.h> to declare them: the two fences take one memory order and
// give back nothing.
sema_builtin_call :: proc(s: ^Sema, node: NodeId, call: CallExpr) -> (result: TypeId, handled: bool) {
	data, is_name := s.ast.nodes[call.callee].data.(IdentExpr)
	if !is_name {
		return TYPE_NONE, false
	}
	name := data.name
	// The builtins that stand for something simpler are lowered here, by writing
	// what they mean into the node the call was: the generators then see an
	// expression they already know (6.5.1).
	args := ast_list(s.ast, call.args)
	if name == "__builtin_expect" {
		// __builtin_expect ( value, expected ) is the value: the branch prediction
		// it hints at is a guess about how often a branch is taken, and nothing
		// this compiler does depends on it.
		if len(args) != 2 {
			sema_error(s, node, "__builtin_expect takes two arguments")
			return TYPE_INT, true
		}
		sema_value(s, args[1])
		s.ast.nodes[node].data = NodeData(ParenExpr{inner = args[0]})
		return sema_value(s, args[0]), true
	}
	if name == "__builtin_inf" || name == "__builtin_inff" || name == "__builtin_infl" ||
	   name == "__builtin_huge_val" || name == "__builtin_huge_valf" || name == "__builtin_huge_vall" ||
	   name == "__builtin_nan" || name == "__builtin_nanf" || name == "__builtin_nanl" {
		// The infinity and the NaN of a floating type, which <math.h> writes as a
		// call because neither has a spelling in C (7.12). The node becomes the
		// constant itself, so it is a constant everywhere.
		return sema_float_constant_call(s, node, name, args), true
	}
	if name == "__builtin_strlen" {
		// The length of a string, counted where the program runs: a pointer to its
		// first character goes in and the count comes back (7.24.6.3).
		if len(args) != 1 {
			sema_error(s, node, "__builtin_strlen takes one string")
			return TYPE_ULONG, true
		}
		type_id := sema_expr(s, args[0])
		if type_id != TYPE_NONE {
			// A string is named by a pointer to it, or by the characters of a literal,
			// which are an array (6.3.2.1).
			stripped := type_strip_atomic(&s.pool.types, type_id)
			_, is_array := types_get(&s.pool.types, stripped).data.(ArrayType)
			if !type_is_pointer(&s.pool.types, stripped) && !is_array {
				sema_error(s, args[0], "__builtin_strlen takes a string")
			}
		}
		s.ast.nodes[node].data = NodeData(StrlenExpr{string = args[0]})
		return TYPE_ULONG, true
	}
	if name == "__builtin_choose_expr" {
		// The first argument is a constant, and the value is the branch it picks. The
		// branch it does not pick is not checked at all, which is the point of it
		// (7.1.4p1).
		if len(args) != 3 {
			sema_error(s, node, "__builtin_choose_expr takes a constant and two expressions")
			return TYPE_INT, true
		}
		condition, constant := sema_constant(s, args[0])
		if !constant {
			sema_error(s, args[0], "the first argument of __builtin_choose_expr is not a constant")
			return TYPE_INT, true
		}
		chosen := condition != 0 ? args[1] : args[2]
		s.ast.nodes[node].data = NodeData(ParenExpr{inner = chosen})
		return sema_value(s, chosen), true
	}
	if name == "__builtin_unreachable" || name == "__builtin_trap" {
		// Both leave the machine an instruction that stops it: unreachable is the
		// promise that the place is never reached, and trap stops a program that gets
		// there (7.1.4p1).
		if len(args) != 0 {
			sema_error(s, node, "%s takes no arguments", name)
		}
		s.ast.nodes[node].data = NodeData(TrapExpr{unreachable = name == "__builtin_unreachable"})
		return TYPE_VOID, true
	}
	if kind, is_memory := memory_builtin(name); is_memory {
		return sema_memory_builtin_call(s, node, kind, args), true
	}
	if bit, is_bit := bit_builtin(name); is_bit {
		return sema_bit_builtin_call(s, node, bit, args), true
	}
	if name == "__builtin_complex" {
		// __builtin_complex ( real , imaginary ) is the complex value the two make,
		// which is what <complex.h> writes __CMPLX in terms of. Both parts are real
		// numbers, and the value is complex of the wider of their kinds (7.3).
		if len(args) != 2 {
			sema_error(s, node, "__builtin_complex takes a real part and an imaginary part")
			return TYPE_COMPLEX_DOUBLE, true
		}
		real_type := sema_expr(s, args[0])
		imaginary_type := sema_expr(s, args[1])
		for part_type, part in ([]TypeId{real_type, imaginary_type}) {
			if part_type != TYPE_NONE && !type_is_floating(&s.pool.types, part_type) {
				sema_error(s, args[part], "__builtin_complex takes two real numbers")
				return TYPE_COMPLEX_DOUBLE, true
			}
		}
		type_id := complex_of_type(type_of_wider_float(&s.pool.types, real_type, imaginary_type))
		s.ast.nodes[node].data = NodeData(ComplexExpr{real = args[0], imaginary = args[1]})
		return type_id, true
	}
	if name == "__builtin_alloca" {
		// __builtin_alloca ( size ) is the room <alloca.h> asks for: the node becomes
		// the allocation itself, which each backend makes its own way, and the value
		// is the address of the room (7.22.3).
		if len(args) != 1 {
			sema_error(s, node, "__builtin_alloca takes one size")
			return types_add_pointer(&s.pool.types, TYPE_VOID), true
		}
		size := sema_expr(s, args[0])
		if size != TYPE_NONE && !type_is_integer(&s.pool.types, size) {
			sema_error(s, args[0], "the size given to __builtin_alloca is not an integer")
		}
		s.ast.nodes[node].data = NodeData(AllocaExpr{size = args[0]})
		return types_add_pointer(&s.pool.types, TYPE_VOID), true
	}
	if name == "__builtin_constant_p" {
		// Whether the argument is a constant expression, which is a constant itself:
		// a header asks this to choose between an initializer and a call (6.6).
		if len(args) != 1 {
			sema_error(s, node, "__builtin_constant_p takes one argument")
			return TYPE_INT, true
		}
		_, constant := sema_constant(s, args[0])
		// A string literal is a constant as gcc counts one, though it is not an
		// integer constant expression, and a header that asks about one expects
		// the answer gcc gives.
		if _, is_string := s.ast.nodes[args[0]].data.(StringLiteral); is_string {
			constant = true
		}
		s.ast.nodes[node].data = NodeData(IntLiteral{value = constant ? 1 : 0, base = .Decimal, suffix = .None})
		return TYPE_INT, true
	}
	if name != "__atomic_thread_fence" && name != "__atomic_signal_fence" {
		return TYPE_NONE, false
	}
	if len(args) != 1 {
		sema_error(s, node, "%s takes one memory order", name)
		return TYPE_VOID, true
	}
	order := sema_value(s, args[0])
	if !type_is_integer(&s.pool.types, order) {
		sema_error(s, args[0], "a memory order is an integer")
	}
	return TYPE_VOID, true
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
	converted := make([]NodeId, len(args), context.temp_allocator)
	changed := false
	for arg, i in args {
		type_id := sema_value(s, arg)
		converted[i] = arg
		if i >= len(params) || !function.has_prototype {
			continue
		}
		sema_check_assign(s, arg, params[i], type_id, "argument")
		if sema_needs_argument_cast(&s.pool.types, type_id, params[i]) {
			converted[i] = sema_argument_cast(s, arg, params[i])
			changed = true
		}
	}
	// The arguments are converted where they are written, so that every generator
	// converts them the same way, in the same place (6.5.2.2p6).
	if changed {
		updated := call
		updated.args = ast_add_list(s.ast, converted)
		s.ast.nodes[node].data = NodeData(updated)
	}
}

// sema_needs_argument_cast says whether an argument of one scalar type passed to a
// parameter of another has to be converted: the parameter type is what the callee
// reads, whatever the argument's own type was (6.5.2.2p6).
sema_needs_argument_cast :: proc(types: ^Types, from, to: TypeId) -> bool {
	if type_same_unqualified(types, from, to) {
		return false
	}
	return type_is_scalar(types, from) && type_is_scalar(types, to)
}

// sema_argument_cast puts a cast node around an argument, typed as the parameter it
// is passed to. It has no type name of its own, which is how an implicit conversion
// is told from one that was written out.
sema_argument_cast :: proc(s: ^Sema, arg: NodeId, target: TypeId) -> NodeId {
	span := ast_span(s.ast, arg)
	return ast_add(s.ast, span, CastExpr{type = NULL_NODE, operand = arg}, target)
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
	if field, found := record_member(types, record, name); found {
		return field.type
	}
	sema_error(s, node, "%s has no member named '%s'", type_string(s, object), expression.name)
	return TYPE_INT
}

// ---------------------------------------------------------------------------
// Unary expressions
// ---------------------------------------------------------------------------

sema_unary_expr :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr) -> TypeId {
	operand := sema_expr(s, expression.operand)
	switch expression.op {
	case .AddressOf:
		return sema_address_of(s, expression, operand)
	case .Deref:
		return sema_deref(s, node, expression, operand)
	case .Plus, .Minus:
		return sema_unary_promoted(s, node, expression, operand, "a unary operator", false)
	case .BitNot:
		return sema_unary_promoted(s, node, expression, operand, "'~'", true)
	case .LogicalNot:
		return sema_logical_not(s, node, expression)
	case .PreIncrement, .PreDecrement, .PostIncrement, .PostDecrement:
		return sema_increment(s, node, expression, operand)
	case:
		return operand
	}
}

@(private = "file")
sema_address_of :: proc(s: ^Sema, expression: UnaryExpr, operand: TypeId) -> TypeId {
	if sema_is_bit_field(s, expression.operand) {
		// A bit-field has no address of its own (6.5.3.2).
		sema_error(s, expression.operand, "a bit-field has no address, so '&' cannot be applied to it")
	} else if !sema_is_lvalue(s, expression.operand) && !sema_is_function_designator(s, expression.operand) {
		sema_error(s, expression.operand, "the operand of '&' must be an object")
	} else if sema_is_register_object(s, expression.operand) {
		// An object declared register is kept where the machine likes, so it has no
		// address to take (6.5.3.2p1).
		sema_error(s, expression.operand, "the address of an object declared register cannot be taken")
	}
	return types_add_pointer(&s.pool.types, operand)
}

// sema_is_register_object reports whether an lvalue names an object declared
// register, or a member of one, which may not have its address taken either
// (6.5.3.2p1).
@(private = "file")
sema_is_register_object :: proc(s: ^Sema, node: NodeId) -> bool {
	current := node
	for {
		#partial switch data in s.ast.nodes[current].data {
		case IdentExpr:
			symbol := s.ast.nodes[current].symbol
			return symbol != NO_SYMBOL && s.symbols[symbol].storage == .Register
		case MemberExpr:
			current = data.object
		case IndexExpr:
			current = data.array
		case ParenExpr:
			current = data.inner
		case:
			return false
		}
	}
}

// sema_element_type is the type an index of an array or a pointer selects.
sema_element_type :: proc(types: ^Types, type_id: TypeId) -> TypeId {
	#partial switch data in types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data {
	case PointerType:
		return data.pointee
	case ArrayType:
		return data.element
	}
	return type_id
}

// sema_is_bit_field reports whether an expression names a bit-field member.
sema_is_bit_field :: proc(s: ^Sema, node: NodeId) -> bool {
	member, is_member := s.ast.nodes[node].data.(MemberExpr)
	if !is_member {
		return false
	}
	object_type := s.ast.nodes[member.object].type
	if member.is_arrow {
		// "p->m" reads the member of what p points at.
		object_type = sema_element_type(&s.pool.types, object_type)
	}
	record, is_record := types_get(&s.pool.types, object_type).data.(RecordType)
	if !is_record {
		return false
	}
	name := pool_intern_string(s.pool, member.name)
	path := make([dynamic]int, context.temp_allocator)
	if !record_field_path(&s.pool.types, record, name, &path) {
		return false
	}
	// The last index of the path names the member itself.
	last := path[len(path) - 1]
	return types_fields(&s.pool.types, record)[last].bit_width >= 0
}

// sema_is_function_designator reports whether an expression names a function.
// '&' accepts one: a function designator already stands for its address, and C
// says so explicitly (6.5.3.2), so &f and f are the same pointer.
@(private = "file")
sema_is_function_designator :: proc(s: ^Sema, node: NodeId) -> bool {
	#partial switch data in s.ast.nodes[node].data {
	case IdentExpr:
		symbol := s.ast.nodes[node].symbol
		return symbol != NO_SYMBOL && s.symbols[symbol].kind == .Function
	}
	return false
}

@(private = "file")
sema_deref :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr, operand: TypeId) -> TypeId {
	types := &s.pool.types
	value := type_decay(types, operand)
	if pointer, ok := types_get(types, value).data.(PointerType); ok {
		return pointer.pointee
	}
	sema_error(s, node, "the operand of '*' must be a pointer, not %s", type_string(s, value))
	return TYPE_INT
}

// sema_unary_promoted checks a unary operator that takes one number, and returns
// the type the operand promotes to.
@(private = "file")
sema_unary_promoted :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr, operand: TypeId, what: string, integers_only: bool) -> TypeId {
	types := &s.pool.types
	value := sema_promote(s, expression.operand, operand)
	ok := integers_only ? type_is_integer(types, value) : type_is_arithmetic(types, value)
	if !ok {
		sema_error(s, node, "the operand of %s must be %s, not %s", what, integers_only ? "an integer" : "arithmetic", type_string(s, value))
		return TYPE_INT
	}
	return value
}

@(private = "file")
sema_logical_not :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr) -> TypeId {
	value := sema_value(s, expression.operand)
	if !type_is_scalar(&s.pool.types, value) {
		sema_error(s, node, "the operand of '!' must be a scalar, not %s", type_string(s, value))
	}
	return TYPE_INT
}

@(private = "file")
sema_increment :: proc(s: ^Sema, node: NodeId, expression: UnaryExpr, operand: TypeId) -> TypeId {
	types := &s.pool.types
	if !sema_is_lvalue(s, expression.operand) {
		sema_error(s, expression.operand, "this must be an object that can be changed")
	} else if sema_is_const_object(s, expression.operand) {
		sema_error(s, expression.operand, "this object is const, so it cannot be changed")
	}
	value := type_strip_atomic(types, operand)
	if !type_is_arithmetic(types, value) && !type_is_pointer(types, value) {
		sema_error(s, node, "this must be a number or a pointer, not %s", type_string(s, operand))
		return TYPE_INT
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
		// "p->m" is "(*p).m", and *p is an object whatever p points at, which is
		// what makes offsetof work on a pointer to nothing (6.5.3.2).
		if data.is_arrow {
			return true
		}
		return sema_is_lvalue(s, data.object)
	case UnaryExpr:
		return data.op == .Deref
	case ParenExpr:
		return sema_is_lvalue(s, data.inner)
	case CompoundLiteral:
		// A compound literal is an object with no name: it has an address and can
		// be assigned to, as if it were a variable (6.5.2.5).
		return true
	}
	return false
}

// ---------------------------------------------------------------------------
// Casts
// ---------------------------------------------------------------------------

sema_cast_expr :: proc(s: ^Sema, node: NodeId, expression: CastExpr) -> TypeId {
	// A cast with no type name of its own is the conversion a call put around an
	// argument, which the node is already typed as: reaching it again, as a
	// constant expression does, is not an error (6.5.2.2p6).
	if expression.type == NULL_NODE {
		return s.ast.nodes[node].type
	}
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
	#partial switch expression.op {
	case .ShiftLeft, .ShiftRight:
		return sema_shift(s, node, expression, left, right)
	case .LogicalAnd, .LogicalOr:
		return sema_logical(s, node, left, right)
	case .Less, .Greater, .LessEqual, .GreaterEqual, .Equal, .NotEqual:
		return sema_comparison(s, node, expression, left, right)
	case .Add, .Sub:
		return sema_additive(s, node, expression.op, left, right)
	}
	return sema_binary_number(s, node, expression.op, left, right)
}

@(private = "file")
sema_shift :: proc(s: ^Sema, node: NodeId, expression: BinaryExpr, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	if !type_is_integer(types, sema_promote(s, expression.left, left)) || !type_is_integer(types, sema_promote(s, expression.right, right)) {
		sema_error(s, node, "the operands of a shift must be integers")
		return TYPE_INT
	}
	return sema_promote(s, expression.left, left)
}

@(private = "file")
sema_logical :: proc(s: ^Sema, node: NodeId, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	if !type_is_scalar(types, left) || !type_is_scalar(types, right) {
		sema_error(s, node, "the operands of a logical operator must be scalars")
	}
	return TYPE_INT
}

@(private = "file")
sema_comparison :: proc(s: ^Sema, node: NodeId, expression: BinaryExpr, left, right: TypeId) -> TypeId {
	sema_check_comparison(s, node, expression.left, expression.right, left, right)
	return TYPE_INT
}

// sema_binary_number checks the binary operators that take two numbers.
@(private = "file")
sema_binary_number :: proc(s: ^Sema, node: NodeId, op: BinaryOp, left, right: TypeId) -> TypeId {
	#partial switch op {
	case .Mul, .Div:
		return sema_arithmetic(s, node, left, right)
	case .Mod:
		return sema_integer_operator(s, node, left, right, "'%'")
	case .BitAnd, .BitOr, .BitXor:
		return sema_integer_operator(s, node, left, right, "a bit operator")
	}
	return TYPE_INT
}

// sema_integer_operator checks an operator that needs two integers.
@(private = "file")
sema_integer_operator :: proc(s: ^Sema, node: NodeId, left, right: TypeId, what: string) -> TypeId {
	value := sema_arithmetic(s, node, left, right)
	if !type_is_integer(&s.pool.types, value) {
		sema_error(s, node, "the operands of %s must be integers, not %s", what, type_string(s, value))
		return TYPE_INT
	}
	return value
}

// sema_arithmetic applies the usual arithmetic conversions to two operands and
// reports operands that are not arithmetic.
sema_arithmetic :: proc(s: ^Sema, node: NodeId, left, right: TypeId) -> TypeId {
	types := &s.pool.types
	// An _Atomic object takes part in arithmetic as its own type: the atomic part
	// is about how it is accessed, not about what it holds.
	plain_left := type_strip_atomic(types, left)
	plain_right := type_strip_atomic(types, right)
	if !type_is_arithmetic(types, plain_left) || !type_is_arithmetic(types, plain_right) {
		sema_error(s, node, "both operands must be numbers, not %s and %s", type_string(s, left), type_string(s, right))
		return TYPE_INT
	}
	return sema_usual_arithmetic(s, plain_left, plain_right)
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
			// The difference is counted in elements of the type they point at, so
			// both have to point at compatible types (6.5.6p3).
			if !sema_pointers_compatible(s, left, right) {
				sema_error(s, node, "the two pointers of a subtraction must point at compatible types")
			}
			return TYPE_LONG
		}
		if left_pointer && type_is_integer(types, right) {
			return left
		}
	}
	return sema_arithmetic(s, node, left, right)
}

// sema_pointers_compatible says whether two pointer types point at compatible
// types, which a subtraction and a comparison need. A void pointer stands for any
// object pointer, as it does in an assignment.
sema_pointers_compatible :: proc(s: ^Sema, left, right: TypeId) -> bool {
	types := &s.pool.types
	left_pointer, left_ok := types_get(types, type_strip_atomic(types, left)).data.(PointerType)
	right_pointer, right_ok := types_get(types, type_strip_atomic(types, right)).data.(PointerType)
	if !left_ok || !right_ok {
		return false
	}
	if type_same_unqualified(types, left_pointer.pointee, right_pointer.pointee) {
		return true
	}
	_, left_void := types_get(types, type_strip_atomic(types, left_pointer.pointee)).data.(VoidType)
	_, right_void := types_get(types, type_strip_atomic(types, right_pointer.pointee)).data.(VoidType)
	return left_void || right_void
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
	} else if sema_is_const_object(s, expression.target) {
		sema_error(s, expression.target, "this object is const, so it cannot be assigned to")
	}
	if expression.op != .Assign {
		return sema_compound_assign(s, node, expression, target, value)
	}
	sema_check_assign(s, expression.value, target, value, "assignment")
	return type_unqualified(s, target)
}

// sema_is_const_object reports whether an object was declared const, which makes
// writing to it an error (6.3.1.1).
sema_is_const_object :: proc(s: ^Sema, node: NodeId) -> bool {
	type_id := s.ast.nodes[node].type
	if type_id == TYPE_NONE {
		return false
	}
	types := &s.pool.types
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		return false
	}
	return .Const in types_get(types, type_id).qualifiers
}

// sema_compound_assign checks "a op= b", where op applies to both operands.
sema_compound_assign :: proc(s: ^Sema, node: NodeId, expression: AssignExpr, target, value: TypeId) -> TypeId {
	types := &s.pool.types
	// An _Atomic object is combined as its own type: what is atomic about it is
	// how it is accessed, not what it holds.
	inner := type_strip_atomic(types, target)
	#partial switch expression.op {
	case .ShiftLeftAssign, .ShiftRightAssign:
		if !type_is_integer(types, inner) || !type_is_integer(types, value) {
			sema_error(s, node, "the operands of a shift must be integers")
		}
	case .AddAssign, .SubAssign:
		if !type_is_arithmetic(types, inner) && !type_is_pointer(types, inner) {
			sema_error(s, node, "this operator needs a number or a pointer, not %s", type_string(s, target))
		}
	case:
		if !type_is_arithmetic(types, inner) || !type_is_arithmetic(types, value) {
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
	// A null pointer constant beside a pointer gives that pointer type, and the
	// constant is converted to it (6.5.15p6).
	if type_is_pointer(types, then_type) && sema_is_null_constant(s, expression.else_expr, else_type) {
		return then_type
	}
	if type_is_pointer(types, else_type) && sema_is_null_constant(s, expression.then_expr, then_type) {
		return else_type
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
	for __index in 0 ..< (expression.exprs).count {
		item := ast_list_index(s.ast, expression.exprs, __index)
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
	for __index in 0 ..< (expression.associations).count {
		association := ast_list_index(s.ast, expression.associations, __index)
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

