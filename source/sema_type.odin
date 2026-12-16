package main

import "core:fmt"
import "core:strings"

// Types of declarations: what a specifier-qualifier-list means, what a
// declarator adds to it, and what a struct, union or enum defines. The types
// themselves live in types.odin.

// sema_specs_type is the type a declaration's specifiers give, before its
// declarator is applied.
sema_specs_type :: proc(s: ^Sema, specs: DeclSpecs) -> TypeId {
	base := TYPE_NONE
	if specs.type != NULL_NODE {
		base = sema_type_spec(s, specs.type)
	}
	builtins := ast_list(s.ast, specs.builtins)
	if len(builtins) > 0 {
		if base != TYPE_NONE {
			sema_error(s, specs.type, "two or more data types in the declaration")
			return base
		}
		base = sema_builtin_type(s, builtins, specs.type)
	}
	if base == TYPE_NONE {
		base = TYPE_INT
	}
	// "restrict" may only qualify a pointer type (6.7.3p2). In a declaration it is
	// written on the pointer itself, so one on the specifiers is a mistake.
	if .Restrict in specs.qualifiers && !type_is_pointer(&s.pool.types, base) {
		sema_error(s, specs.type, "'restrict' may only qualify a pointer, not %s", type_string(s, base))
	}
	return types_qualified(&s.pool.types, base, specs.qualifiers)
}

// sema_type_spec is the type of the struct, union, enum, typedef name or
// _Atomic type of a declaration.
sema_type_spec :: proc(s: ^Sema, id: NodeId) -> TypeId {
	#partial switch data in s.ast.nodes[id].data {
	case StructType:
		return sema_record_type(s, id, data)
	case EnumType:
		return sema_enum_type(s, id, data)
	case TypedefName:
		return sema_typedef_type(s, id, data)
	case AtomicType:
		return types_add_atomic(&s.pool.types, sema_type_name_type(s, data.type))
	}
	return TYPE_NONE
}

// sema_declare_builtin_types gives the program the type names a compiler may
// provide before any header is read. __builtin_va_list is the System V x86-64
// va_list: an array of one struct __va_list_tag, holding where the next integer
// and the next floating point argument are in the register save area, where the
// arguments that did not fit in registers begin, and that save area itself
// (3.5.7). A system header names that builtin, as musl's bits/alltypes.h does, and
// lands on the type the backend already reads, so the freestanding <stdarg.h> is a
// typedef of it rather than a second copy of the struct.
sema_declare_builtin_types :: proc(s: ^Sema) {
	types := &s.pool.types
	tag := pool_intern_string(s.pool, "__va_list_tag")
	record := types_add_record(types, .Struct, tag)
	types_complete_record(
		types,
		record,
		[]RecordField {
			{name = pool_intern_string(s.pool, "gp_offset"), type = TYPE_UINT, bit_width = -1},
			{name = pool_intern_string(s.pool, "fp_offset"), type = TYPE_UINT, bit_width = -1},
			{
				name = pool_intern_string(s.pool, "overflow_arg_area"),
				type = types_add_pointer(types, TYPE_VOID),
				bit_width = -1,
			},
			{
				name = pool_intern_string(s.pool, "reg_save_area"),
				type = types_add_pointer(types, TYPE_VOID),
				bit_width = -1,
			},
		},
	)
	// The tag names the same type, as it does for the compiler this one is
	// measured against: "struct __va_list_tag" and __builtin_va_list are one type.
	s.tags[tag] = record
	sema_define(
		s,
		Symbol {
			name = pool_intern_string(s.pool, "__builtin_va_list"),
			kind = .Typedef,
			type = types_add_array(types, record, 1),
		},
	)
}

sema_typedef_type :: proc(s: ^Sema, id: NodeId, name: TypedefName) -> TypeId {
	symbol := sema_lookup(s, pool_intern_string(s.pool, name.name))
	if symbol == NO_SYMBOL || s.symbols[symbol].kind != .Typedef {
		sema_error(s, id, "unknown type name '%s'", name.name)
		return TYPE_INT
	}
	return s.symbols[symbol].type
}

// sema_type_name_type is the type of a type-name, as in a cast or sizeof.
sema_type_name_type :: proc(s: ^Sema, id: NodeId) -> TypeId {
	if resolved, ok := s.type_names[id]; ok {
		return resolved
	}
	type_name := s.ast.nodes[id].data.(TypeName)
	base := sema_specs_type(s, type_name.specs)
	type_id := sema_declarator_type(s, base, type_name.declarator)
	s.type_names[id] = type_id
	return type_id
}

// sema_declarator_type applies a declarator to the type its specifiers give.
//
// The declarator is read from the outside in, which is how C writes it: a '*'
// wraps the type, and an array or function suffix is handed the type of what it
// is attached to. "int (*a)[3]" is a pointer to an array because the pointer is
// inside the parentheses and the array is outside them.
sema_declarator_type :: proc(s: ^Sema, base: TypeId, declarator: NodeId) -> TypeId {
	if declarator == NULL_NODE {
		return base
	}
	data := s.ast.nodes[declarator].data.(Declarator)
	type_id := base
	for __index in 0 ..< (data.pointer).count {
		level := ast_list_index(s.ast, data.pointer, __index)
		qualifiers := s.ast.nodes[level].data.(PointerLevel).qualifiers
		type_id = types_add_pointer(&s.pool.types, type_id, qualifiers)
	}
	return sema_direct_type(s, type_id, data.direct)
}

sema_direct_type :: proc(s: ^Sema, base: TypeId, direct: NodeId) -> TypeId {
	if direct == NULL_NODE {
		return base
	}
	#partial switch data in s.ast.nodes[direct].data {
	case IdentDeclarator:
		return base
	case ParenDeclarator:
		return sema_declarator_type(s, base, data.inner)
	case ArrayDeclarator:
		return sema_direct_type(s, sema_array_type(s, base, direct, data), data.element)
	case FuncDeclarator:
		return sema_direct_type(s, sema_function_type(s, base, data), data.result)
	}
	return base
}

// sema_array_type builds the array type an array declarator declares, with the
// element type it is given.
sema_array_type :: proc(s: ^Sema, element: TypeId, id: NodeId, array: ArrayDeclarator) -> TypeId {
	if array.is_star {
		return types_add_variable_array(&s.pool.types, element)
	}
	if array.size == NULL_NODE {
		return types_add_incomplete_array(&s.pool.types, element)
	}
	count, ok := sema_constant(s, array.size)
	if !ok {
		// A variable length array, allowed at block scope (6.7.5.2). The bound is
		// checked as a value even so: the backend works it out at run time, and it
		// needs the type of the expression to do that.
		sema_value(s, array.size)
		return types_add_variable_array(&s.pool.types, element, array.size)
	}
	if count < 0 {
		sema_error(s, id, "an array cannot have a negative size")
		return types_add_incomplete_array(&s.pool.types, element)
	}
	if !type_is_complete(&s.pool.types, element) {
		sema_error(s, id, "an array element type must be complete")
	}
	return types_add_array(&s.pool.types, element, u64(count))
}

// sema_function_type builds the function type a function declarator declares,
// with the result type it is given.
sema_function_type :: proc(s: ^Sema, result: TypeId, function: FuncDeclarator) -> TypeId {
	params := make([dynamic]TypeId, context.temp_allocator)
	has_prototype := true
	// A parameter may be named in the size of one that comes after it, "int f(int
	// n, int a[n])", so the parameters are declared as their types are worked out
	// (6.7.5.2). They are in a scope of their own, which ends with the list.
	sema_push_scope(s)
	defer sema_pop_scope(s)
	for __index in 0 ..< (function.params).count {
		param := ast_list_index(s.ast, function.params, __index)
		param_decl := s.ast.nodes[param].data.(ParamDecl)
		if alignments := ast_list(s.ast, param_decl.specs.alignments); len(alignments) > 0 {
			sema_error(s, alignments[0], "a parameter cannot ask for an alignment")
		}
		base := sema_specs_type(s, param_decl.specs)
		type_id := sema_declarator_type(s, base, param_decl.declarator)
		if name, has_name := declarator_name(s.ast, s.pool, param_decl.declarator); has_name {
			sema_define(s, Symbol{
				name = name,
				kind = .Parameter,
				type = type_decay(&s.pool.types, type_id),
				decl = param,
			})
		}
		append(&params, type_decay(&s.pool.types, type_id))
	}
	if len(params) == 1 && type_is_void(&s.pool.types, params[0]) {
		// "(void)" is a function with no parameters.
		resize(&params, 0)
	}
	// "int f()" says nothing about the parameters, so it is not a prototype; only
	// a list of them, or the "void" of "int f(void)", says what a call takes
	// (6.7.6.3).
	if len(ast_list(s.ast, function.old_names)) > 0 || len(ast_list(s.ast, function.params)) == 0 {
		has_prototype = false
	}
	if type_is_array(&s.pool.types, result) {
		sema_error(s, function.result, "a function cannot return an array")
	}
	if type_is_function(&s.pool.types, result) {
		sema_error(s, function.result, "a function cannot return a function")
	}
	return types_add_function(&s.pool.types, result, params[:], function.is_variadic, has_prototype)
}

// ---------------------------------------------------------------------------
// Struct, union and enum types
// ---------------------------------------------------------------------------

// sema_record_type is the type of a struct or union specifier, defining the
// body the first time it is seen.
sema_record_type :: proc(s: ^Sema, id: NodeId, record: StructType) -> TypeId {
	kind := record.kind == .Union ? RecordKind.Union : RecordKind.Struct
	name := pool_intern_string(s.pool, record.name)
	if !record.has_body {
		if existing, ok := s.tags[name]; ok {
			return existing
		}
		// A forward declaration, complete only once the body is seen.
		type_id := types_add_record(&s.pool.types, kind, name)
		s.tags[name] = type_id
		return type_id
	}
	// A specifier with no tag is a type of its own every time it is written, so it
	// is not kept under a name where a second one would find it.
	if record.name == "" {
		fields := sema_record_fields(s, record)
		defer delete(fields)
		sema_check_flexible_member(s, id, fields[:])
		type_id := types_add_record(&s.pool.types, kind, name)
		types_complete_record(&s.pool.types, type_id, fields[:])
		return type_id
	}
	type_id, exists := s.tags[name]
	if !exists {
		type_id = types_add_record(&s.pool.types, kind, name)
		s.tags[name] = type_id
	} else if type_is_complete(&s.pool.types, type_id) {
		sema_error(s, id, "%s '%s' is defined twice", kind == .Union ? "union" : "struct", record.name)
		return type_id
	}
	fields := sema_record_fields(s, record)
	defer delete(fields)
	sema_check_flexible_member(s, id, fields[:])
	types_complete_record(&s.pool.types, type_id, fields[:])
	return type_id
}

// sema_check_flexible_member checks a member of unknown size, which C calls a
// flexible array member: it has to be the last member of a struct, and something
// has to come before it (6.7.2.1).
sema_check_flexible_member :: proc(s: ^Sema, id: NodeId, fields: []RecordField) {
	types := &s.pool.types
	for field, index in fields {
		if type_size(types, field.type) != 0 {
			continue
		}
		if index + 1 < len(fields) {
			sema_error(s, id, "a member of unknown size must be the last member")
		} else if index == 0 {
			sema_error(s, id, "a flexible array member needs a member before it")
		}
	}
}

// sema_record_fields lays out the members of a struct or union body.
sema_record_fields :: proc(s: ^Sema, record: StructType) -> [dynamic]RecordField {
	fields := make([dynamic]RecordField)
	for __index in 0 ..< (record.members).count {
		member := ast_list_index(s.ast, record.members, __index)
		#partial switch data in s.ast.nodes[member].data {
		case FieldDecl:
			base := sema_specs_type(s, data.specs)
			if len(ast_list(s.ast, data.fields)) == 0 {
				sema_anonymous_member(s, &fields, base, record.kind)
				continue
			}
			sema_fields(s, &fields, member, base, data)
		case StaticAssert:
			sema_static_assert(s, data)
		}
	}
	return fields
}

// sema_anonymous_member adds the members of a member that has no name to the
// record that holds it: C11 (6.7.2.1) says they are members of the enclosing
// record, reached without a name in between, so they are added in its place.
sema_anonymous_member :: proc(s: ^Sema, fields: ^[dynamic]RecordField, type_id: TypeId, parent: StructKind) {
	types := &s.pool.types
	record, is_record := types_get(types, type_strip_atomic(types, type_id)).data.(RecordType)
	if !is_record {
		return
	}
	// The members of an anonymous struct follow one another exactly as the flat list
	// lays them out, so a struct adds them in its place. Nothing else can be said
	// flat: the members of a union share one offset, and a struct inside a union
	// starts at the union's offset but its own members follow one another inside it,
	// so either stays a member of its own with no name, and the walk through members
	// with no name reaches what it holds (6.7.2.1p13).
	_ = parent
	// A member with no name of its own stays one member, with no name: a name inside
	// it is reached through it (6.7.2.1p13), and braces around its own values group
	// them for it, so the flat list would lose where each one belongs.
	append(fields, RecordField{name = NULL_STRING, type = type_id, bit_width = -1})
}

// sema_fields adds the members of one field declaration to the fields of a
// struct or union.
sema_fields :: proc(s: ^Sema, fields: ^[dynamic]RecordField, id: NodeId, base: TypeId, field_decl: FieldDecl) {
	for __index in 0 ..< (field_decl.fields).count {
		field := ast_list_index(s.ast, field_decl.fields, __index)
		data := s.ast.nodes[field].data.(Field)
		type_id := sema_declarator_type(s, base, data.declarator)
		name := NULL_STRING
		if data.declarator != NULL_NODE {
			name, _ = declarator_name(s.ast, s.pool, data.declarator)
		}
		bit_width: i32 = -1
		if data.bit_width != NULL_NODE {
			width, ok := sema_constant(s, data.bit_width)
			if !ok {
				sema_error(s, data.bit_width, "a bit-field width must be an integer constant")
			} else if !type_is_integer(&s.pool.types, type_id) {
				sema_error(s, field, "a bit-field must have an integer type")
			} else if width < 0 || width > i64(type_size(&s.pool.types, type_id) * 8) {
				// The width may not be negative and may not reach past the bits of the
				// type the field would have without the colon (6.7.2.1p3).
				sema_error(s, data.bit_width, "a bit-field of this type cannot be %d bits wide", width)
			} else {
				bit_width = i32(width)
			}
		}
		// A member may ask for an alignment more than once, and the strictest is
		// the one it gets (6.7.5p5).
		alignment: u64 = 0
		for __index in 0 ..< (field_decl.specs.alignments).count {
			node := ast_list_index(s.ast, field_decl.specs.alignments, __index)
			if bit_width >= 0 {
				sema_error(s, node, "a bit-field cannot ask for an alignment")
			} else {
				alignment = max(alignment, sema_alignment(s, node, type_id))
			}
		}
		append(fields, RecordField{name = name, type = type_id, bit_width = bit_width, alignment = alignment})
	}
	_ = id
}

// sema_enum_type is the type of an enum specifier, with its enumerators defined
// as symbols of type int.
sema_enum_type :: proc(s: ^Sema, id: NodeId, enum_type: EnumType) -> TypeId {
	name := pool_intern_string(s.pool, enum_type.name)
	if !enum_type.has_body {
		if existing, ok := s.tags[name]; ok {
			return existing
		}
		type_id := types_add_enum(&s.pool.types, name, TYPE_INT, nil)
		s.tags[name] = type_id
		return type_id
	}
	enumerators := make([dynamic]EnumConstant)
	defer delete(enumerators)
	sema_enumerators(s, enum_type, &enumerators)
	type_id := types_add_enum(&s.pool.types, name, TYPE_INT, enumerators[:])
	s.tags[name] = type_id
	return type_id
}

// sema_enumerators defines the enumerators of an enum, one after another.
@(private = "file")
sema_enumerators :: proc(s: ^Sema, enum_type: EnumType, enumerators: ^[dynamic]EnumConstant) {
	next: i64 = 0
	for __index in 0 ..< (enum_type.enumerators).count {
		enumerator_id := ast_list_index(s.ast, enum_type.enumerators, __index)
		enumerator := s.ast.nodes[enumerator_id].data.(Enumerator)
		value := enumerator_value(s, enumerator, next)
		next = value + 1
		name_id := pool_intern_string(s.pool, enumerator.name)
		sema_define(s, Symbol{name = name_id, kind = .Enumerator, type = TYPE_INT, decl = enumerator_id, value = value})
		append(enumerators, EnumConstant{name = name_id, value = value})
	}
}

// enumerator_value returns the value of an enumerator: its own constant, or one
// more than the enumerator before it.
@(private = "file")
enumerator_value :: proc(s: ^Sema, enumerator: Enumerator, next: i64) -> i64 {
	if enumerator.value == NULL_NODE {
		return next
	}
	constant, ok := sema_constant(s, enumerator.value)
	if !ok {
		sema_error(s, enumerator.value, "an enumerator value must be an integer constant")
		return next
	}
	return constant
}

// ---------------------------------------------------------------------------
// Builtin type keywords
// ---------------------------------------------------------------------------

// sema_builtin_type combines the builtin type keywords of a declaration, as in
// "unsigned long long int", into one type (6.7.2).
sema_builtin_type :: proc(s: ^Sema, builtins: []NodeId, span_node: NodeId) -> TypeId {
	counts: [BuiltinType]int
	for id in builtins {
		counts[s.ast.nodes[id].data.(BuiltinSpec).type] += 1
	}
	signed := counts[.Signed] > 0
	unsigned := counts[.Unsigned] > 0
	if signed && unsigned {
		sema_error(s, span_node, "a type cannot be both signed and unsigned")
		return TYPE_INT
	}
	if !sema_builtin_specifiers(s, counts, signed, unsigned, span_node) {
		return TYPE_INT
	}
	if type_id, ok := builtin_other_type(s, counts, span_node); ok {
		return type_id
	}
	return builtin_integer_type(s, counts, signed, unsigned)
}

// sema_builtin_specifiers reports the lists of type specifiers that name no type:
// a keyword that appears more often than it may, more than one type named, and the
// combinations the standard does not have, such as "long float" or "short double"
// (6.7.2p2). It says whether the list names a type.
@(private = "file")
sema_builtin_specifiers :: proc(s: ^Sema, counts: [BuiltinType]int, signed, unsigned: bool, span_node: NodeId) -> bool {
	ok := true
	// "long" may appear twice, to write "long long", and every other keyword once.
	for kind in BuiltinType {
		limit := kind == .Long ? 2 : 1
		if counts[kind] <= limit {
			continue
		}
		ok = false
		if limit == 2 {
			sema_error(s, span_node, "'long' may appear at most twice in a type")
		} else {
			sema_error(s, span_node, "'%s' may appear only once in a type", builtin_spelling(kind))
		}
	}
	// The type the list names, of the ones a declaration may name: at most one of
	// them, and none means int.
	family := BuiltinType.Int
	families := 0
	for kind in ([]BuiltinType{.Void, .Bool, .Char, .Int, .Float, .Double}) {
		if counts[kind] > 0 {
			family = kind
			families += 1
		}
	}
	if families > 1 {
		sema_error(s, span_node, "a type cannot be more than one of void, _Bool, char, int, float and double")
		return false
	}
	// "short" and "long" narrow and widen an integer, and "long" doubles a double
	// once: nothing else goes with them.
	names_int := family == .Int
	if counts[.Short] > 0 && !names_int {
		sema_error(s, span_node, "'short' cannot be used with the other type specifiers here")
		ok = false
	}
	if counts[.Long] > 0 && !names_int && !(family == .Double && counts[.Long] == 1) {
		sema_error(s, span_node, "'long' cannot be used with the other type specifiers here")
		ok = false
	}
	if counts[.Short] > 0 && counts[.Long] > 0 {
		sema_error(s, span_node, "'short' and 'long' cannot be used together")
		ok = false
	}
	// "signed" and "unsigned" apply to an integer type.
	if (signed || unsigned) && !names_int && family != .Char {
		sema_error(s, span_node, "'signed' and 'unsigned' apply to an integer type")
		ok = false
	}
	return ok
}

// builtin_spelling is the keyword a builtin type is written with.
builtin_spelling :: proc(kind: BuiltinType) -> string {
	#partial switch kind {
	case .Void:
		return "void"
	case .Bool:
		return "_Bool"
	case .Char:
		return "char"
	case .Int:
		return "int"
	case .Float:
		return "float"
	case .Double:
		return "double"
	case .Signed:
		return "signed"
	case .Unsigned:
		return "unsigned"
	case .Short:
		return "short"
	case .Long:
		return "long"
	case .Complex:
		return "_Complex"
	}
	return "type"
}

// builtin_other_type returns the type of the keywords that are not about
// integers, when the declaration has one.
@(private = "file")
builtin_other_type :: proc(s: ^Sema, counts: [BuiltinType]int, span_node: NodeId) -> (TypeId, bool) {
	if counts[.Void] > 0 {
		return TYPE_VOID, true
	}
	if counts[.Bool] > 0 {
		return TYPE_BOOL, true
	}
	if counts[.Complex] > 0 {
		return sema_complex_type(s, counts, span_node), true
	}
	if counts[.Float] > 0 {
		return TYPE_FLOAT, true
	}
	if counts[.Double] > 0 {
		return counts[.Long] > 0 ? TYPE_LDOUBLE : TYPE_DOUBLE, true
	}
	return TYPE_NONE, false
}

// builtin_integer_type returns the integer type the keywords name.
@(private = "file")
builtin_integer_type :: proc(s: ^Sema, counts: [BuiltinType]int, signed, unsigned: bool) -> TypeId {
	if counts[.Char] > 0 {
		return sema_char_type(signed, unsigned)
	}
	if counts[.Short] > 0 {
		return unsigned ? TYPE_USHORT : TYPE_SHORT
	}
	switch counts[.Long] {
	case 0:
	case 1:
		return unsigned ? TYPE_ULONG : TYPE_LONG
	case:
		return unsigned ? TYPE_ULLONG : TYPE_LLONG
	}
	return unsigned ? TYPE_UINT : TYPE_INT
}

@(private = "file")
sema_char_type :: proc(signed, unsigned: bool) -> TypeId {
	if signed {
		return TYPE_SCHAR
	}
	if unsigned {
		return TYPE_UCHAR
	}
	return TYPE_CHAR
}

@(private = "file")
sema_complex_type :: proc(s: ^Sema, counts: [BuiltinType]int, span_node: NodeId) -> TypeId {
	if counts[.Double] > 0 {
		if counts[.Long] > 0 {
			return TYPE_COMPLEX_LDOUBLE
		}
		return TYPE_COMPLEX_DOUBLE
	}
	if counts[.Float] > 0 {
		return TYPE_COMPLEX_FLOAT
	}
	sema_error(s, span_node, "_Complex needs float, double or long double")
	return TYPE_COMPLEX_DOUBLE
}

// ---------------------------------------------------------------------------
// Types as text, for diagnostics
// ---------------------------------------------------------------------------

// type_text is the C spelling of a type, for diagnostics and for tests that
// look at what an expression's type came out as.
type_text :: proc(pool: ^Pool, id: TypeId) -> string {
	s := Sema{pool = pool}
	return type_string(&s, id)
}

type_string :: proc(s: ^Sema, id: TypeId) -> string {
	b := strings.builder_make(context.temp_allocator)
	write_type_string(&b, s, id)
	return strings.to_string(b)
}

@(private = "file")
write_type_string :: proc(b: ^strings.Builder, s: ^Sema, id: TypeId) {
	if id == TYPE_NONE {
		strings.write_string(b, "<none>")
		return
	}
	types := &s.pool.types
	t := types_get(types, id)
	write_qualifiers_string(b, t.qualifiers)
	#partial switch data in t.data {
	case VoidType:
		strings.write_string(b, "void")
	case BoolType:
		strings.write_string(b, "_Bool")
	case IntType:
		strings.write_string(b, int_type_string(data))
	case FloatType:
		strings.write_string(b, float_type_string(data))
	case ComplexType:
		write_complex_type(b, data)
	case PointerType:
		write_pointer_type(b, s, data)
	case ArrayType:
		write_array_type(b, s, data)
	case FunctionType:
		write_function_type(b, s, types, data)
	case RecordType:
		write_record_type(b, s, types, data)
	case EnumeratedType:
		write_enum_type(b, s, types, data)
	case AtomicOf:
		write_atomic_type(b, s, data)
	}
}

@(private = "file")
write_complex_type :: proc(b: ^strings.Builder, data: ComplexType) {
	strings.write_string(b, "_Complex ")
	strings.write_string(b, float_type_string(FloatType{kind = data.kind}))
}

@(private = "file")
write_pointer_type :: proc(b: ^strings.Builder, s: ^Sema, data: PointerType) {
	write_type_string(b, s, data.pointee)
	strings.write_string(b, " *")
}

@(private = "file")
write_array_type :: proc(b: ^strings.Builder, s: ^Sema, data: ArrayType) {
	write_type_string(b, s, data.element)
	if data.kind == .Fixed {
		fmt.sbprintf(b, "[%d]", data.count)
		return
	}
	strings.write_string(b, "[]")
}

@(private = "file")
write_function_type :: proc(b: ^strings.Builder, s: ^Sema, types: ^Types, data: FunctionType) {
	write_type_string(b, s, data.result)
	strings.write_string(b, " (")
	for param, i in types_params(types, data) {
		if i > 0 {
			strings.write_string(b, ", ")
		}
		write_type_string(b, s, param)
	}
	if data.is_variadic {
		strings.write_string(b, ", ...")
	}
	strings.write_string(b, ")")
}

@(private = "file")
write_record_type :: proc(b: ^strings.Builder, s: ^Sema, types: ^Types, data: RecordType) {
	record := types_record(types, data)
	keyword := record.kind == .Union ? "union" : "struct"
	if record.name == NULL_STRING {
		fmt.sbprintf(b, "%s <anonymous>", keyword)
		return
	}
	fmt.sbprintf(b, "%s %s", keyword, pool_string(s.pool, record.name))
}

@(private = "file")
write_enum_type :: proc(b: ^strings.Builder, s: ^Sema, types: ^Types, data: EnumeratedType) {
	e := types_enum(types, data)
	if e.name == NULL_STRING {
		strings.write_string(b, "enum <anonymous>")
		return
	}
	fmt.sbprintf(b, "enum %s", pool_string(s.pool, e.name))
}

@(private = "file")
write_atomic_type :: proc(b: ^strings.Builder, s: ^Sema, data: AtomicOf) {
	strings.write_string(b, "_Atomic(")
	write_type_string(b, s, data.inner)
	strings.write_string(b, ")")
}

@(private = "file")
write_qualifiers_string :: proc(b: ^strings.Builder, qualifiers: TypeQualifiers) {
	if .Const in qualifiers {
		strings.write_string(b, "const ")
	}
	if .Volatile in qualifiers {
		strings.write_string(b, "volatile ")
	}
	if .Restrict in qualifiers {
		strings.write_string(b, "restrict ")
	}
}

int_type_string :: proc(int: IntType) -> string {
	if int.is_plain_char {
		return "char"
	}
	switch int.kind {
	case .Char:
		return int.is_signed ? "signed char" : "unsigned char"
	case .Short:
		return int.is_signed ? "short" : "unsigned short"
	case .Int:
		return int.is_signed ? "int" : "unsigned int"
	case .Long:
		return int.is_signed ? "long" : "unsigned long"
	case .LongLong:
		return int.is_signed ? "long long" : "unsigned long long"
	}
	return "int"
}

float_type_string :: proc(float: FloatType) -> string {
	switch float.kind {
	case .Float:
		return "float"
	case .Double:
		return "double"
	case .LongDouble:
		return "long double"
	}
	return "double"
}
