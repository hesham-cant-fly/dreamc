package main

// Semantic C11 types (ISO/IEC 9899:2011 6.2.5), as the compiler sees them after
// declarations are resolved. This is separate from the AST: the AST records how
// a type was written, this records what it is.
//
// Same layout as the AST: every type lives in one flat array (Types.types) and
// is referred to by a TypeId, a 32 bit index. TYPE_NONE, the largest TypeId,
// means "no type"; every other value is a real index, starting at 0. Variable length parts (function parameters, struct fields,
// enumerators) are ranges (List) into flat side arrays.
//
// Types are interned: building the same type twice returns the same TypeId, so
// two types are equal exactly when their TypeIds are equal. Structs, unions and
// enums are nominal: each declaration gets its own record or enum entry
// (Types.records, Types.enums) and the type refers to it, so "const struct foo"
// and "struct foo" share one body. Names are StringIds from the Pool.
//
// Typedefs are not types here. A typedef name resolves to the type it names.
// Qualifiers (const, volatile, restrict, atomic) are stored on the Type, so
// "const int" and "int" are two different TypeIds that share the same kind.

TypeId :: distinct u32

TYPE_NONE :: TypeId(max(u32))

IntKind :: enum {
	Char, // plain char, signedness is implementation defined
	Short,
	Int,
	Long,
	LongLong,
}

FloatKind :: enum {
	Float,
	Double,
	LongDouble,
}

IntType :: struct {
	kind:      IntKind,
	// Ignored for Char when plain. See is_plain_char.
	is_signed: bool,
	// true only for plain "char", which is distinct from both signed char and
	// unsigned char.
	is_plain_char: bool,
}

FloatType :: struct {
	kind: FloatKind,
}

// _Complex float, double or long double.
ComplexType :: struct {
	kind: FloatKind,
}

VoidType :: struct {}

// _Bool
BoolType :: struct {}

PointerType :: struct {
	pointee: TypeId,
}

ArrayKind :: enum {
	Fixed, // int a[4]
	Incomplete, // int a[]
	Variable, // int a[n], size only known at run time
}

ArrayType :: struct {
	element: TypeId,
	kind:    ArrayKind,
	// Number of elements, only meaningful when kind is Fixed.
	count:   u64,
	// Nonzero for Variable arrays so that each one stays a distinct type.
	unique:  u32,
	// For a variable length array, the expression the declaration gave as the
	// bound: the size is worked out from it while the program runs (6.7.5.2).
	bound:   NodeId,
}

FunctionType :: struct {
	result:      TypeId,
	// Parameter types, a range of Types.lists.
	params:      List,
	is_variadic: bool,
	// false for "int f()", where the parameters are unspecified (C11 6.7.6.3).
	has_prototype: bool,
}

RecordKind :: enum {
	Struct,
	Union,
}

RecordId :: distinct u32
EnumId :: distinct u32

// A struct or union type. The declaration itself is in Types.records.
RecordType :: struct {
	record: RecordId,
}

// The declaration of a struct or union. Two records are the same type only if
// they are the same RecordId, not when their fields look alike.
Record :: struct {
	kind:        RecordKind,
	name:        StringId, // NULL_STRING when anonymous
	// false until the body is seen (a forward declaration, "struct foo;").
	is_complete: bool,
	// A range of Types.fields.
	fields:      List,
}

RecordField :: struct {
	name:      StringId, // NULL_STRING for anonymous struct/union members and unnamed bit-fields
	type:      TypeId,
	// Width in bits, or -1 when the field is not a bit-field.
	bit_width: i32,
	// The alignment the member asked for with _Alignas, or 0 for the one its type
	// gives it (6.7.5).
	alignment: u64,
}

// An enum type. The declaration itself is in Types.enums.
EnumeratedType :: struct {
	id: EnumId,
}

Enum :: struct {
	name:        StringId, // NULL_STRING when anonymous
	is_complete: bool,
	// The integer type that holds the values, usually int.
	underlying:  TypeId,
	// A range of Types.enumerators.
	enumerators: List,
}

EnumConstant :: struct {
	name:  StringId,
	value: i64,
}

// _Atomic ( type-name ). The qualifier form "_Atomic int" is stored as the
// Atomic bit in Type.qualifiers instead.
AtomicOf :: struct {
	inner: TypeId,
}

TypeData :: union {
	VoidType,
	BoolType,
	IntType,
	FloatType,
	ComplexType,
	PointerType,
	ArrayType,
	FunctionType,
	RecordType,
	EnumeratedType,
	AtomicOf,
}

Type :: struct {
	// Reuses TypeQualifiers from the AST (Const, Restrict, Volatile, Atomic).
	qualifiers: TypeQualifiers,
	data:       TypeData,
}

Types :: struct {
	types:       [dynamic]Type,
	// Parameter type lists of function types.
	lists:       [dynamic]TypeId,
	records:     [dynamic]Record,
	enums:       [dynamic]Enum,
	fields:      [dynamic]RecordField,
	enumerators: [dynamic]EnumConstant,
	// Interning table: hash of a type to the TypeIds with that hash.
	lookup:      map[u64][dynamic]TypeId,
	next_unique: u32,
}

// The builtin types are created by types_init at fixed indices, so they can be
// used without a lookup.
TYPE_VOID :: TypeId(0)
TYPE_BOOL :: TypeId(1)
TYPE_CHAR :: TypeId(2) // plain char
TYPE_SCHAR :: TypeId(3)
TYPE_UCHAR :: TypeId(4)
TYPE_SHORT :: TypeId(5)
TYPE_USHORT :: TypeId(6)
TYPE_INT :: TypeId(7)
TYPE_UINT :: TypeId(8)
TYPE_LONG :: TypeId(9)
TYPE_ULONG :: TypeId(10)
TYPE_LLONG :: TypeId(11)
TYPE_ULLONG :: TypeId(12)
TYPE_FLOAT :: TypeId(13)
TYPE_DOUBLE :: TypeId(14)
TYPE_LDOUBLE :: TypeId(15)
TYPE_COMPLEX_FLOAT :: TypeId(16)
TYPE_COMPLEX_DOUBLE :: TypeId(17)
TYPE_COMPLEX_LDOUBLE :: TypeId(18)

types_init :: proc(types: ^Types, allocator := context.allocator) {
	types.types = make([dynamic]Type, allocator)
	types.lists = make([dynamic]TypeId, allocator)
	types.records = make([dynamic]Record, allocator)
	types.enums = make([dynamic]Enum, allocator)
	types.fields = make([dynamic]RecordField, allocator)
	types.enumerators = make([dynamic]EnumConstant, allocator)
	types.lookup = make(map[u64][dynamic]TypeId, allocator)
	// The order here must match the TYPE_* constants above.
	types_intern(types, VoidType{})
	types_intern(types, BoolType{})
	types_intern(types, IntType{kind = .Char, is_signed = true, is_plain_char = true})
	types_intern(types, IntType{kind = .Char, is_signed = true})
	types_intern(types, IntType{kind = .Char})
	types_intern(types, IntType{kind = .Short, is_signed = true})
	types_intern(types, IntType{kind = .Short})
	types_intern(types, IntType{kind = .Int, is_signed = true})
	types_intern(types, IntType{kind = .Int})
	types_intern(types, IntType{kind = .Long, is_signed = true})
	types_intern(types, IntType{kind = .Long})
	types_intern(types, IntType{kind = .LongLong, is_signed = true})
	types_intern(types, IntType{kind = .LongLong})
	types_intern(types, FloatType{kind = .Float})
	types_intern(types, FloatType{kind = .Double})
	types_intern(types, FloatType{kind = .LongDouble})
	types_intern(types, ComplexType{kind = .Float})
	types_intern(types, ComplexType{kind = .Double})
	types_intern(types, ComplexType{kind = .LongDouble})
}

types_destroy :: proc(types: ^Types) {
	for _, bucket in types.lookup {
		delete(bucket)
	}
	delete(types.lookup)
	delete(types.types)
	delete(types.lists)
	delete(types.records)
	delete(types.enums)
	delete(types.fields)
	delete(types.enumerators)
	types^ = {}
}

// Returns the TypeId of this type, adding it only if it does not exist yet.
types_intern :: proc(types: ^Types, data: TypeData, qualifiers: TypeQualifiers = {}) -> TypeId {
	t := Type{qualifiers = qualifiers, data = data}
	hash := type_hash(types, t)
	if bucket, ok := types.lookup[hash]; ok {
		for id in bucket {
			if type_equal(types, types.types[id], t) {
				return id
			}
		}
	}
	id := TypeId(len(types.types))
	append(&types.types, t)
	bucket, found := types.lookup[hash]
	if !found {
		// Not a zero dynamic array: that would allocate with context.allocator.
		bucket = make([dynamic]TypeId, types.types.allocator)
	}
	append(&bucket, id)
	types.lookup[hash] = bucket
	return id
}

types_get :: proc(types: ^Types, id: TypeId) -> ^Type {
	assert(id != TYPE_NONE && int(id) < len(types.types))
	return &types.types[id]
}

@(private = "file")
mix :: proc(h: u64, x: u64) -> u64 {
	return (h ~ x) * 0x100000001b3
}

@(private = "file")
type_hash :: proc(types: ^Types, t: Type) -> u64 {
	h := mix(0xcbf29ce484222325, u64(transmute(u8)t.qualifiers))
	switch v in t.data {
	case VoidType:
		h = mix(h, 1)
	case BoolType:
		h = mix(h, 2)
	case IntType:
		h = mix(mix(mix(mix(h, 3), u64(v.kind)), u64(v.is_signed)), u64(v.is_plain_char))
	case FloatType:
		h = mix(mix(h, 4), u64(v.kind))
	case ComplexType:
		h = mix(mix(h, 5), u64(v.kind))
	case PointerType:
		h = mix(mix(h, 6), u64(v.pointee))
	case ArrayType:
		h = mix(mix(mix(mix(mix(h, 7), u64(v.element)), u64(v.kind)), v.count), u64(v.unique))
	case FunctionType:
		h = mix(mix(mix(mix(h, 8), u64(v.result)), u64(v.is_variadic)), u64(v.has_prototype))
		for p in types_params(types, v) {
			h = mix(h, u64(p))
		}
	case RecordType:
		h = mix(mix(h, 9), u64(v.record))
	case EnumeratedType:
		h = mix(mix(h, 10), u64(v.id))
	case AtomicOf:
		h = mix(mix(h, 11), u64(v.inner))
	}
	return h
}

type_equal :: proc(types: ^Types, a, b: Type) -> bool {
	if a.qualifiers != b.qualifiers {
		return false
	}
	if fa, ok := a.data.(FunctionType); ok {
		fb, ok2 := b.data.(FunctionType)
		if !ok2 || fa.result != fb.result || fa.is_variadic != fb.is_variadic || fa.has_prototype != fb.has_prototype {
			return false
		}
		pa := types_params(types, fa)
		pb := types_params(types, fb)
		if len(pa) != len(pb) {
			return false
		}
		for i in 0 ..< len(pa) {
			if pa[i] != pb[i] {
				return false
			}
		}
		return true
	}
	return a.data == b.data
}

// The same type with extra qualifiers added. Returns id itself when nothing
// changes. Not valid for function types, which cannot be qualified.
types_qualified :: proc(types: ^Types, id: TypeId, qualifiers: TypeQualifiers) -> TypeId {
	t := types_get(types, id)
	if qualifiers <= t.qualifiers {
		return id
	}
	_, is_function := t.data.(FunctionType)
	assert(!is_function)
	return types_intern(types, t.data, t.qualifiers + qualifiers)
}

// The same type with all qualifiers removed (the unqualified version, 6.2.5p27).
types_unqualified :: proc(types: ^Types, id: TypeId) -> TypeId {
	t := types_get(types, id)
	if t.qualifiers == {} {
		return id
	}
	return types_intern(types, t.data)
}

// ---------------------------------------------------------------------------
// Constructors
// ---------------------------------------------------------------------------

types_add_pointer :: proc(types: ^Types, pointee: TypeId, qualifiers: TypeQualifiers = {}) -> TypeId {
	return types_intern(types, PointerType{pointee = pointee}, qualifiers)
}

types_add_array :: proc(types: ^Types, element: TypeId, count: u64) -> TypeId {
	return types_intern(types, ArrayType{element = element, kind = .Fixed, count = count})
}

types_add_incomplete_array :: proc(types: ^Types, element: TypeId) -> TypeId {
	return types_intern(types, ArrayType{element = element, kind = .Incomplete})
}

// Every variable length array is its own type.
types_add_variable_array :: proc(types: ^Types, element: TypeId, bound := NULL_NODE) -> TypeId {
	types.next_unique += 1
	return types_intern(types, ArrayType{element = element, kind = .Variable, unique = types.next_unique, bound = bound})
}

types_add_function :: proc(
	types: ^Types,
	result: TypeId,
	params: []TypeId,
	is_variadic := false,
	has_prototype := true,
) -> TypeId {
	start := u32(len(types.lists))
	types_len := len(types.types)
	append(&types.lists, ..params)
	id := types_intern(
		types,
		FunctionType {
			result = result,
			params = List{start = start, count = u32(len(params))},
			is_variadic = is_variadic,
			has_prototype = has_prototype,
		},
	)
	// The type already existed, so drop the copy of the parameters just added.
	if int(id) < types_len {
		resize(&types.lists, int(start))
	}
	return id
}

types_add_atomic :: proc(types: ^Types, inner: TypeId) -> TypeId {
	return types_intern(types, AtomicOf{inner = inner})
}

// Declares a new struct or union without a body. Every call is a new type.
// Complete it with types_complete_record.
types_add_record :: proc(types: ^Types, kind: RecordKind, name: StringId) -> TypeId {
	record := RecordId(len(types.records))
	append(&types.records, Record{kind = kind, name = name})
	return types_intern(types, RecordType{record = record})
}

types_complete_record :: proc(types: ^Types, id: TypeId, fields: []RecordField) {
	start := u32(len(types.fields))
	append(&types.fields, ..fields)
	record := &types.records[types_get(types, id).data.(RecordType).record]
	record.fields = List{start = start, count = u32(len(fields))}
	record.is_complete = true
}

// Every call is a new enum type.
types_add_enum :: proc(types: ^Types, name: StringId, underlying: TypeId, enumerators: []EnumConstant) -> TypeId {
	start := u32(len(types.enumerators))
	append(&types.enumerators, ..enumerators)
	e := EnumId(len(types.enums))
	append(
		&types.enums,
		Enum {
			name = name,
			is_complete = true,
			underlying = underlying,
			enumerators = List{start = start, count = u32(len(enumerators))},
		},
	)
	return types_intern(types, EnumeratedType{id = e})
}

// ---------------------------------------------------------------------------
// Accessors
// ---------------------------------------------------------------------------

types_params :: proc(types: ^Types, function: FunctionType) -> []TypeId {
	return types.lists[function.params.start:function.params.start + function.params.count]
}

types_record :: proc(types: ^Types, record: RecordType) -> ^Record {
	return &types.records[record.record]
}

types_fields :: proc(types: ^Types, record: RecordType) -> []RecordField {
	r := types.records[record.record]
	return types.fields[r.fields.start:r.fields.start + r.fields.count]
}

types_enum :: proc(types: ^Types, e: EnumeratedType) -> ^Enum {
	return &types.enums[e.id]
}

types_enumerators :: proc(types: ^Types, e: EnumeratedType) -> []EnumConstant {
	en := types.enums[e.id]
	return types.enumerators[en.enumerators.start:en.enumerators.start + en.enumerators.count]
}

// ---------------------------------------------------------------------------
// Classification (6.2.5)
// ---------------------------------------------------------------------------

type_is_integer :: proc(types: ^Types, id: TypeId) -> bool {
	#partial switch _ in types_get(types, id).data {
	case BoolType, IntType, EnumeratedType:
		return true
	}
	return false
}

type_is_floating :: proc(types: ^Types, id: TypeId) -> bool {
	_, ok := types_get(types, id).data.(FloatType)
	return ok
}

type_is_arithmetic :: proc(types: ^Types, id: TypeId) -> bool {
	if type_is_integer(types, id) || type_is_floating(types, id) {
		return true
	}
	_, ok := types_get(types, id).data.(ComplexType)
	return ok
}

type_is_scalar :: proc(types: ^Types, id: TypeId) -> bool {
	if type_is_arithmetic(types, id) {
		return true
	}
	_, ok := types_get(types, id).data.(PointerType)
	return ok
}

// Whether the type is void.
type_is_void :: proc(types: ^Types, id: TypeId) -> bool {
	if id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, id).data.(VoidType)
	return ok
}

// Whether the type is an array.
type_is_array :: proc(types: ^Types, id: TypeId) -> bool {
	if id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, id).data.(ArrayType)
	return ok
}

type_is_pointer :: proc(types: ^Types, id: TypeId) -> bool {
	_, ok := types_get(types, id).data.(PointerType)
	return ok
}

type_is_function :: proc(types: ^Types, id: TypeId) -> bool {
	_, ok := types_get(types, id).data.(FunctionType)
	return ok
}

// Complete means the size is known: not void, not an incomplete array, not a
// struct, union or enum without a body.
type_is_complete :: proc(types: ^Types, id: TypeId) -> bool {
	switch t in types_get(types, id).data {
	case VoidType:
		return false
	case ArrayType:
		return t.kind != .Incomplete
	case RecordType:
		return types.records[t.record].is_complete
	case EnumeratedType:
		return types.enums[t.id].is_complete
	case BoolType, IntType, FloatType, ComplexType, PointerType, FunctionType, AtomicOf:
		return true
	}
	return false
}

// ---------------------------------------------------------------------------
// Conversions
// ---------------------------------------------------------------------------

// The type of the value of an expression of this type once array to pointer and
// function to pointer conversion has been applied (C11 6.3.2.1), and with
// _Atomic(T) read as T.
type_decay :: proc(types: ^Types, id: TypeId) -> TypeId {
	#partial switch t in types_get(types, id).data {
	case ArrayType:
		return types_add_pointer(types, t.element)
	case FunctionType:
		return types_add_pointer(types, id)
	case AtomicOf:
		return type_decay(types, t.inner)
	}
	return id
}

// _Atomic(T) read as T, anything else unchanged.
type_strip_atomic :: proc(types: ^Types, id: TypeId) -> TypeId {
	if t, ok := types_get(types, id).data.(AtomicOf); ok {
		return type_strip_atomic(types, t.inner)
	}
	return id
}

// Same type ignoring the top level qualifiers.
type_same_unqualified :: proc(types: ^Types, a, b: TypeId) -> bool {
	// A function type with no prototype is compatible with one that has a
	// prototype when the results agree: the parameter list of a type that says
	// nothing about its parameters cannot contradict the other one (6.7.6.3p15).
	if left, ok := types_get(types, a).data.(FunctionType); ok {
		if right, ok2 := types_get(types, b).data.(FunctionType); ok2 {
			if left.has_prototype != right.has_prototype {
				return type_same_unqualified(types, left.result, right.result) && left.is_variadic == right.is_variadic
			}
		}
	}
	return type_equal(types, Type{data = types_get(types, a).data}, Type{data = types_get(types, b).data})
}

// Pointer to a compatible type, where the target may add qualifiers but not drop
// them, or pointer to void and pointer to an object type (6.5.16.1).
@(private = "file")
pointer_can_coerce :: proc(types: ^Types, from, to: PointerType) -> bool {
	from_pointee := types_get(types, from.pointee)
	to_pointee := types_get(types, to.pointee)
	if !(from_pointee.qualifiers <= to_pointee.qualifiers) {
		return false
	}
	_, from_void := from_pointee.data.(VoidType)
	_, to_void := to_pointee.data.(VoidType)
	if from_void || to_void {
		// A pointer to void converts to and from a pointer to any object, and gcc also
		// converts it to and from a pointer to a function, which ISO C leaves out: a
		// header that returns NULL from a function that hands back a function pointer
		// needs that, and lua's does.
		return true
	}
	return type_same_unqualified(types, from.pointee, to.pointee) || array_can_coerce(types, from.pointee, to.pointee)
}

// array_can_coerce says whether a value of one array type stands for a value of
// another: the element types have to be compatible, and a bound that is not a
// constant expression, or no bound at all, leaves the size open. It is undefined
// behavior when the two bounds turn out to differ while the program runs, so the
// two types are compatible (6.7.6.2p6).
array_can_coerce :: proc(types: ^Types, from, to: TypeId) -> bool {
	from_array, from_ok := types_get(types, from).data.(ArrayType)
	to_array, to_ok := types_get(types, to).data.(ArrayType)
	if !from_ok || !to_ok {
		return false
	}
	// The elements have to be compatible too, which for an array of arrays is the
	// same question one level down.
	if !type_same_unqualified(types, from_array.element, to_array.element) && !array_can_coerce(types, from_array.element, to_array.element) {
		return false
	}
	if from_array.kind != .Fixed || to_array.kind != .Fixed {
		return true
	}
	return from_array.count == to_array.count
}

// Whether a value of type from can be converted to type to without a cast, as
// in an assignment, argument passing or return (6.5.16.1, 6.3).
//
// - arithmetic to arithmetic, including _Bool, enums and complex
// - any scalar to _Bool
// - the same struct, union or other type
// - pointers to compatible types, void * both ways, never dropping qualifiers
// - arrays and functions decay to pointers first
//
// Not allowed: integer to pointer or pointer to integer (needs a cast), and
// float or complex to pointer. The null pointer constant (0 or (void *)0)
// depends on the value, not the type, so the caller has to special case it.
type_can_coerce :: proc(types: ^Types, from, to: TypeId) -> bool {
	from_type := type_decay(types, from)
	// Nothing can be assigned to an array or a function, so the target does not
	// decay.
	to_type := type_strip_atomic(types, to)
	if type_same_unqualified(types, from_type, to_type) {
		return true
	}
	if type_is_arithmetic(types, from_type) && type_is_arithmetic(types, to_type) {
		return true
	}
	if _, ok := types_get(types, to_type).data.(BoolType); ok {
		return type_is_scalar(types, from_type)
	}
	from_pointer, from_ok := types_get(types, from_type).data.(PointerType)
	to_pointer, to_ok := types_get(types, to_type).data.(PointerType)
	if from_ok && to_ok {
		return pointer_can_coerce(types, from_pointer, to_pointer)
	}
	return false
}

// Whether (to)value is valid for a value of type from (6.5.4). The target has to
// be void or a scalar type and the operand a scalar type, so casting a struct,
// even to its own type, is rejected. The operand's array or function type
// decays first, the target's does not (an array is not a valid target).
//
// Pointer to integer and integer to pointer are allowed. Float or complex to
// pointer is not. Whether the result is meaningful, for example a pointer
// squeezed into a smaller integer, is not checked here.
type_can_cast :: proc(types: ^Types, from, to: TypeId) -> bool {
	if _, ok := types_get(types, to).data.(VoidType); ok {
		return true
	}
	from_type := type_decay(types, from)
	to_type := type_strip_atomic(types, to)
	if !type_is_scalar(types, from_type) || !type_is_scalar(types, to_type) {
		return false
	}
	from_pointer := type_is_pointer(types, from_type)
	to_pointer := type_is_pointer(types, to_type)
	if from_pointer && to_pointer {
		return true
	}
	if from_pointer {
		return type_is_integer(types, to_type)
	}
	if to_pointer {
		return type_is_integer(types, from_type)
	}
	return true
}
