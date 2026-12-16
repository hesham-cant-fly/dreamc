package main

// C11 abstract syntax tree (ISO/IEC 9899:2011).
//
// All nodes live in one flat array (Ast.nodes) and refer to each other by
// NodeId, a 32 bit unsigned index. Variable length children (statements in a
// block, call arguments, ...) are stored as a List, a range inside a second flat
// array (Ast.lists) of NodeIds. NULL_NODE, the largest NodeId, means "absent"; every
// other value is a real index, starting at 0.
//
// Fields documented as "one of" hold a NodeId whose node is one of the listed
// kinds. Check it with a type switch on ast_get(ast, id).data.

NodeId :: distinct u32

NULL_NODE :: NodeId(max(u32))

// Semantic aliases. They are the same type as NodeId and only document intent.
Expr :: NodeId
Stmt :: NodeId
Decl :: NodeId
TypeNameId :: NodeId

// A slice of Ast.lists. An empty list has count 0.
List :: struct {
	start: u32,
	count: u32,
}

Node :: struct {
	data: NodeData,
	type: TypeId, // TYPE_NONE until semantic analysis assigns one
	// The symbol an identifier names, or NO_SYMBOL. Filled in by the type
	// checker, which is what code generation reads to find an object.
	symbol: SymbolId,
}

Ast :: struct {
	nodes: [dynamic]Node,
	// Parallel to nodes: spans[id] is the source span of nodes[id].
	spans: [dynamic]Span,
	lists: [dynamic]NodeId,
	// Root of the tree, a TranslationUnit node.
	root:  NodeId,
}

ast_init :: proc(ast: ^Ast, allocator := context.allocator) {
	ast.nodes = make([dynamic]Node, allocator)
	ast.spans = make([dynamic]Span, allocator)
	ast.lists = make([dynamic]NodeId, allocator)
	ast.root = NULL_NODE
}

ast_destroy :: proc(ast: ^Ast) {
	delete(ast.nodes)
	delete(ast.spans)
	delete(ast.lists)
	ast^ = {}
}

ast_add :: proc(ast: ^Ast, span: Span, data: NodeData, type_id := TYPE_NONE) -> NodeId {
	id := NodeId(len(ast.nodes))
	append(&ast.nodes, Node{data = data, type = type_id, symbol = NO_SYMBOL})
	append(&ast.spans, span)
	return id
}

ast_get :: proc(ast: ^Ast, id: NodeId) -> ^Node {
	assert(id != NULL_NODE && int(id) < len(ast.nodes))
	return &ast.nodes[id]
}

ast_span :: proc(ast: ^Ast, id: NodeId) -> Span {
	assert(id != NULL_NODE && int(id) < len(ast.spans))
	return ast.spans[id]
}

ast_add_list :: proc(ast: ^Ast, ids: []NodeId) -> List {
	start := u32(len(ast.lists))
	append(&ast.lists, ..ids)
	return List{start = start, count = u32(len(ids))}
}

ast_list :: proc(ast: ^Ast, list: List) -> []NodeId {
	return ast.lists[list.start:list.start + list.count]
}

// ast_list_index reads one entry of a list. A loop that can add nodes has to go
// through this rather than hold a slice of the list: adding a node can move the
// array the list lives in, and a slice taken before the move names whatever moved
// into its place.
ast_list_index :: proc(ast: ^Ast, list: List, index: u32) -> NodeId {
	return ast.lists[list.start + index]
}

// ---------------------------------------------------------------------------
// Node payloads
// ---------------------------------------------------------------------------

NodeData :: union {
	// Translation unit and declarations
	TranslationUnit,
	FunctionDef,
	Declaration,
	InitDeclarator,
	StaticAssert,
	BuiltinSpec,
	TypedefName,
	AtomicType,
	StructType,
	FieldDecl,
	Field,
	EnumType,
	Enumerator,
	// Declarators
	Declarator,
	PointerLevel,
	IdentDeclarator,
	ParenDeclarator,
	ArrayDeclarator,
	FuncDeclarator,
	ParamDecl,
	Name,
	TypeName,
	// Initializers
	InitList,
	InitItem,
	IndexDesignator,
	FieldDesignator,
	// Statements
	LabeledStmt,
	CaseStmt,
	DefaultStmt,
	CompoundStmt,
	ExprStmt,
	IfStmt,
	SwitchStmt,
	WhileStmt,
	DoWhileStmt,
	ForStmt,
	GotoStmt,
	ContinueStmt,
	BreakStmt,
	ReturnStmt,
	// Expressions
	IdentExpr,
	IntLiteral,
	FloatLiteral,
	CharLiteral,
	StringLiteral,
	ParenExpr,
	GenericExpr,
	GenericAssoc,
	IndexExpr,
	CallExpr,
	MemberExpr,
	UnaryExpr,
	SizeofExpr,
	SizeofTypeExpr,
	AlignofExpr,
	CastExpr,
	BinaryExpr,
	AssignExpr,
	CondExpr,
	CommaExpr,
	CompoundLiteral,
	// __builtin_va_start, __builtin_va_arg and __builtin_va_end, which are how
	// <stdarg.h> reaches the arguments a variadic function was called with
	// (7.15). They are builtins and not library functions because va_arg needs a
	// type, which is not an expression.
	VaStartExpr,
	VaArgExpr,
	VaEndExpr,
	// __builtin_strlen ( string ), the length of a string, which a header asks the
	// compiler for instead of declaring the library function.
	StrlenExpr,
	// __builtin_types_compatible_p ( type-name , type-name ), whether two types are
	// the same type, which a header asks while it is compiled.
	TypesCompatibleExpr,
	// __builtin_unreachable and __builtin_trap, which say a place in the program is
	// never reached, or stop a program that gets there.
	TrapExpr,
	// __builtin_memcpy, __builtin_memmove and __builtin_memset, the copies a header
	// asks the compiler for instead of declaring the library function (7.24.1).
	MemoryBuiltinExpr,
	// The bit builtins, which a header reaches for instead of a library call
	// because the machine has an instruction for them (7.1.4p1).
	BitBuiltinExpr,
	// __builtin_complex ( real , imaginary ), the complex value <complex.h> builds
	// from two real numbers.
	ComplexExpr,
	// __builtin_alloca ( size ), the room <alloca.h> asks the compiler to make on
	// the stack, which lasts until the function returns.
	AllocaExpr,
	// __builtin_offsetof ( type-name , member-designator ), which <stddef.h>
	// writes offsetof in terms of. The designator names a member by walking into
	// fields and elements, so it is not an expression the checker could type: it is
	// worked out from the layout of the type (7.17).
	OffsetOfExpr,
}

// ---------------------------------------------------------------------------
// Translation unit
// ---------------------------------------------------------------------------

TranslationUnit :: struct {
	// Each item is one of: FunctionDef, Declaration, StaticAssert.
	decls: List,
}

FunctionDef :: struct {
	specs:      DeclSpecs,
	declarator: NodeId, // Declarator
	// K&R style parameter declarations (Declaration), empty for prototypes.
	old_decls:  List,
	body:       NodeId, // CompoundStmt
}

// ---------------------------------------------------------------------------
// Declarations
// ---------------------------------------------------------------------------

Declaration :: struct {
	specs: DeclSpecs,
	items: List, // InitDeclarator
}

InitDeclarator :: struct {
	declarator: NodeId, // Declarator
	// One of: any expression, InitList. NULL_NODE when there is no initializer.
	init:       NodeId,
}

StaticAssert :: struct {
	cond:    Expr,
	message: NodeId, // StringLiteral
}

StorageClass :: enum {
	None,
	Typedef,
	Extern,
	Static,
	ThreadLocal,
	Auto,
	Register,
}

TypeQualifiers :: bit_set[TypeQualifier]

TypeQualifier :: enum {
	Const,
	Restrict,
	Volatile,
	Atomic,
}

FunctionSpecifiers :: bit_set[FunctionSpecifier]

FunctionSpecifier :: enum {
	Inline,
	Noreturn,
}

BuiltinType :: enum {
	Void,
	Char,
	Short,
	Int,
	Long,
	LongLong,
	Float,
	Double,
	Signed,
	Unsigned,
	Bool,
	Complex,
}

// One builtin type keyword as written.
BuiltinSpec :: struct {
	type: BuiltinType,
}

// The specifiers that appear in a declaration, as written. Combination rules
// (for example "unsigned long long int") are checked by later phases.
DeclSpecs :: struct {
	storage:    StorageClass,
	// _Thread_local, which is not a storage class of its own: a declaration may be
	// "extern _Thread_local" or "static _Thread_local" (6.7.1p4).
	thread_local: bool,
	qualifiers: TypeQualifiers,
	functions:  FunctionSpecifiers,
	builtins:   List, // BuiltinSpec
	// One of: StructType, EnumType, TypedefName, AtomicType. Or NULL_NODE.
	type:       NodeId,
	// _Alignas ( type-name | constant-expression ), once for each one written.
	// One of: TypeName, any expression.
	alignments: List,
}

TypedefName :: struct {
	name: string,
}

// _Atomic ( type-name )
AtomicType :: struct {
	type: NodeId, // TypeName
}

StructKind :: enum {
	Struct,
	Union,
}

StructType :: struct {
	kind:     StructKind,
	name:     string, // empty when anonymous
	// false when the type is only referenced, as in "struct foo *p".
	has_body: bool,
	// Each item is one of: FieldDecl, StaticAssert.
	members:  List,
}

FieldDecl :: struct {
	specs:  DeclSpecs,
	// Field nodes. Empty for anonymous struct or union members.
	fields: List,
}

Field :: struct {
	declarator: NodeId, // Declarator, or NULL_NODE for an unnamed bit-field
	bit_width:  Expr, // or NULL_NODE
}

EnumType :: struct {
	name:        string, // empty when anonymous
	has_body:    bool,
	enumerators: List, // Enumerator
}

Enumerator :: struct {
	name:  string,
	value: Expr, // or NULL_NODE
}

// ---------------------------------------------------------------------------
// Declarators
// ---------------------------------------------------------------------------

// pointer? direct-declarator
Declarator :: struct {
	pointer: List, // PointerLevel, outermost first, empty when there is no '*'
	// One of: IdentDeclarator, ParenDeclarator, ArrayDeclarator, FuncDeclarator.
	// NULL_NODE for an abstract declarator with nothing but pointers.
	direct:  NodeId,
}

// One '*' and its qualifiers.
PointerLevel :: struct {
	qualifiers: TypeQualifiers,
}

IdentDeclarator :: struct {
	name: string,
}

ParenDeclarator :: struct {
	inner: NodeId, // Declarator
}

ArrayDeclarator :: struct {
	// One of: IdentDeclarator, ParenDeclarator, ArrayDeclarator,
	// FuncDeclarator. NULL_NODE in abstract declarators like "[3]".
	element:    NodeId,
	qualifiers: TypeQualifiers,
	is_static:  bool,
	// "[*]" variable length array of unspecified size.
	is_star:    bool,
	size:       Expr, // or NULL_NODE
}

FuncDeclarator :: struct {
	// Same kinds as ArrayDeclarator.element.
	result:      NodeId,
	params:      List, // ParamDecl
	// "..." after the last parameter.
	is_variadic: bool,
	// Identifier list of a K&R definition (Name), empty for prototypes.
	old_names:   List,
}

ParamDecl :: struct {
	specs:      DeclSpecs,
	declarator: NodeId, // Declarator, or NULL_NODE
}

// A bare identifier, used where no other context applies.
Name :: struct {
	name: string,
}

// specifier-qualifier-list abstract-declarator?
TypeName :: struct {
	specs:      DeclSpecs,
	declarator: NodeId, // Declarator, or NULL_NODE
}

// ---------------------------------------------------------------------------
// Initializers
// ---------------------------------------------------------------------------

InitList :: struct {
	items: List, // InitItem
}

InitItem :: struct {
	// Each item is one of: IndexDesignator, FieldDesignator.
	designators: List,
	// One of: any expression, InitList.
	value:       NodeId,
}

// [ constant-expression ]
IndexDesignator :: struct {
	index: Expr,
}

// . identifier
FieldDesignator :: struct {
	name: string,
}

// ---------------------------------------------------------------------------
// Statements
// ---------------------------------------------------------------------------

LabeledStmt :: struct {
	label: string,
	body:  Stmt,
}

CaseStmt :: struct {
	value: Expr,
	body:  Stmt,
}

DefaultStmt :: struct {
	body: Stmt,
}

CompoundStmt :: struct {
	// Each item is one of: any statement, Declaration, StaticAssert.
	items: List,
}

// A null statement has no expression.
ExprStmt :: struct {
	expr: Expr, // or NULL_NODE
}

IfStmt :: struct {
	cond:      Expr,
	then_body: Stmt,
	else_body: Stmt, // or NULL_NODE
}

SwitchStmt :: struct {
	cond: Expr,
	body: Stmt,
}

WhileStmt :: struct {
	cond: Expr,
	body: Stmt,
}

DoWhileStmt :: struct {
	body: Stmt,
	cond: Expr,
}

ForStmt :: struct {
	// One of: any expression, Declaration. Or NULL_NODE.
	init: NodeId,
	cond: Expr, // or NULL_NODE
	step: Expr, // or NULL_NODE
	body: Stmt,
}

GotoStmt :: struct {
	label: string,
}

ContinueStmt :: struct {}

BreakStmt :: struct {}

ReturnStmt :: struct {
	value: Expr, // or NULL_NODE
}

// ---------------------------------------------------------------------------
// Expressions
// ---------------------------------------------------------------------------

IdentExpr :: struct {
	name: string,
}

IntSuffix :: enum {
	None,
	U,
	L,
	UL,
	LL,
	ULL,
}

IntBase :: enum {
	Decimal,
	Octal,
	Hex,
}

IntLiteral :: struct {
	value:  u64,
	base:   IntBase,
	suffix: IntSuffix,
}

FloatSuffix :: enum {
	None,
	F,
	L,
}

FloatLiteral :: struct {
	// Source spelling, kept so hex floats and precision are not lost.
	text:      string,
	suffix:    FloatSuffix,
	imaginary: bool, // written with an i suffix: the value is the imaginary part
	// The value itself, for a constant the compiler made rather than read: the
	// infinity and the NaN <math.h> asks for have no spelling in the source (7.12).
	value:     f64,
	has_value: bool,
}

// Encoding prefix of a character or string literal.
EncodingPrefix :: enum {
	None,
	Wide, // L"..." wchar_t
	Utf8, // u8"..."
	Utf16, // u"..." char16_t
	Utf32, // U"..." char32_t
}

CharLiteral :: struct {
	prefix: EncodingPrefix,
	// Decoded value of the (first) character.
	value:  u32,
}

// Adjacent string literals are concatenated into a single node.
StringLiteral :: struct {
	prefix: EncodingPrefix,
	// Decoded contents, without the terminating NUL.
	value:  string,
}

ParenExpr :: struct {
	inner: Expr,
}

// _Generic ( controlling-expression , association-list )
GenericExpr :: struct {
	controlling:  Expr,
	associations: List, // GenericAssoc
}

GenericAssoc :: struct {
	type:  NodeId, // TypeName, or NULL_NODE for the "default" association
	value: Expr,
}

IndexExpr :: struct {
	array: Expr,
	index: Expr,
}

CallExpr :: struct {
	callee: Expr,
	args:   List, // expressions
}

MemberExpr :: struct {
	object:   Expr,
	name:     string,
	// true for "->", false for ".".
	is_arrow: bool,
}

UnaryOp :: enum {
	AddressOf,
	Deref,
	Plus,
	Minus,
	BitNot,
	LogicalNot,
	PreIncrement,
	PreDecrement,
	PostIncrement,
	PostDecrement,
}

UnaryExpr :: struct {
	op:      UnaryOp,
	operand: Expr,
}

// sizeof unary-expression
SizeofExpr :: struct {
	operand: Expr,
}

// sizeof ( type-name )
SizeofTypeExpr :: struct {
	type: NodeId, // TypeName
}

// __builtin_va_start ( ap, last ): ap is the va_list of the function.
VaStartExpr :: struct {
	ap: Expr,
}

// __builtin_va_arg ( ap, type-name ): the next argument, read as that type.
VaArgExpr :: struct {
	ap:   Expr,
	type: NodeId, // TypeName
}

// __builtin_va_end ( ap ).
VaEndExpr :: struct {
	ap: Expr,
}

// __builtin_strlen ( string ): the number of characters before the null that ends
// the string, which is what strlen gives back (7.24.6.3).
StrlenExpr :: struct {
	string: Expr,
}

// __builtin_types_compatible_p ( type-name , type-name ): 1 when the two name the
// same type, 0 when they do not. The qualifiers of the types are not part of it
// (7.1.4p1).
TypesCompatibleExpr :: struct {
	first:  NodeId, // TypeName
	second: NodeId, // TypeName
}

// __builtin_unreachable ( ) and __builtin_trap ( ): both leave the machine with an
// instruction that stops it, and unreachable is the promise that it never gets
// there at all (7.1.4p1).
TrapExpr :: struct {
	unreachable: bool,
}

// MemoryBuiltin is the copy a memory builtin makes.
MemoryBuiltin :: enum {
	Memcpy,
	Memmove,
	Memset,
}

// __builtin_memcpy ( to , from , count ), __builtin_memmove ( to , from , count ) and
// __builtin_memset ( to , byte , count ): the value is the address of the object
// written.
MemoryBuiltinExpr :: struct {
	kind:   MemoryBuiltin,
	to:     Expr,
	from:   Expr, // the byte written, for memset
	count:  Expr,
}

// BitBuiltin is the bit builtin a call names.
BitBuiltin :: enum {
	Bswap,
	Clz,
	Ctz,
	Ffs,
	Popcount,
}

// __builtin_bswap16 and the rest of the bit builtins: one operand, and the width of
// the machine word the name asks for, in bytes.
BitBuiltinExpr :: struct {
	kind:    BitBuiltin,
	width:   int,
	operand: Expr,
}

// __builtin_complex ( real , imaginary ): the complex value the two real numbers
// make, which is how <complex.h> builds one (7.3).
ComplexExpr :: struct {
	real:      Expr,
	imaginary: Expr,
}

// __builtin_alloca ( size ): room on the stack for an object whose size is only
// known while the program runs. The address of the room is the value.
AllocaExpr :: struct {
	size: Expr,
}

// __builtin_offsetof ( type-name , member-designator ): the distance in bytes from
// the start of the type to the member the designator names.
OffsetOfExpr :: struct {
	type:       NodeId, // TypeName
	designator: Expr, // a name, then the fields and elements after it
}

// _Alignof ( type-name )
AlignofExpr :: struct {
	type: NodeId, // TypeName
}

CastExpr :: struct {
	type:    NodeId, // TypeName
	operand: Expr,
}

BinaryOp :: enum {
	Mul,
	Div,
	Mod,
	Add,
	Sub,
	ShiftLeft,
	ShiftRight,
	Less,
	Greater,
	LessEqual,
	GreaterEqual,
	Equal,
	NotEqual,
	BitAnd,
	BitXor,
	BitOr,
	LogicalAnd,
	LogicalOr,
}

BinaryExpr :: struct {
	op:    BinaryOp,
	left:  Expr,
	right: Expr,
}

AssignOp :: enum {
	Assign,
	MulAssign,
	DivAssign,
	ModAssign,
	AddAssign,
	SubAssign,
	ShiftLeftAssign,
	ShiftRightAssign,
	BitAndAssign,
	BitXorAssign,
	BitOrAssign,
}

AssignExpr :: struct {
	op:     AssignOp,
	target: Expr,
	value:  Expr,
}

CondExpr :: struct {
	cond:      Expr,
	then_expr: Expr,
	else_expr: Expr,
}

CommaExpr :: struct {
	exprs: List, // expressions
}

// ( type-name ) { initializer-list }
CompoundLiteral :: struct {
	type: NodeId, // TypeName
	init: NodeId, // InitList
}

// ---------------------------------------------------------------------------
// Constructors: one ast_add_<kind> per node kind. Each adds the node with its
// span and returns its NodeId.
// ---------------------------------------------------------------------------

ast_add_translation_unit :: proc(ast: ^Ast, span: Span, decls: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, TranslationUnit{decls = decls}, type_id)
}

ast_add_function_def :: proc(ast: ^Ast, span: Span, specs: DeclSpecs, declarator: NodeId, old_decls: List, body: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, FunctionDef{specs = specs, declarator = declarator, old_decls = old_decls, body = body}, type_id)
}

ast_add_declaration :: proc(ast: ^Ast, span: Span, specs: DeclSpecs, items: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, Declaration{specs = specs, items = items}, type_id)
}

ast_add_init_declarator :: proc(ast: ^Ast, span: Span, declarator: NodeId, init: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, InitDeclarator{declarator = declarator, init = init}, type_id)
}

ast_add_static_assert :: proc(ast: ^Ast, span: Span, cond: Expr, message: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, StaticAssert{cond = cond, message = message}, type_id)
}

ast_add_builtin_spec :: proc(ast: ^Ast, span: Span, type: BuiltinType, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, BuiltinSpec{type = type}, type_id)
}

ast_add_typedef_name :: proc(ast: ^Ast, span: Span, name: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, TypedefName{name = name}, type_id)
}

ast_add_atomic_type :: proc(ast: ^Ast, span: Span, type: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, AtomicType{type = type}, type_id)
}

ast_add_struct_type :: proc(ast: ^Ast, span: Span, kind: StructKind, name: string, has_body: bool, members: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, StructType{kind = kind, name = name, has_body = has_body, members = members}, type_id)
}

ast_add_field_decl :: proc(ast: ^Ast, span: Span, specs: DeclSpecs, fields: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, FieldDecl{specs = specs, fields = fields}, type_id)
}

ast_add_field :: proc(ast: ^Ast, span: Span, declarator: NodeId, bit_width: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, Field{declarator = declarator, bit_width = bit_width}, type_id)
}

ast_add_enum_type :: proc(ast: ^Ast, span: Span, name: string, has_body: bool, enumerators: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, EnumType{name = name, has_body = has_body, enumerators = enumerators}, type_id)
}

ast_add_enumerator :: proc(ast: ^Ast, span: Span, name: string, value: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, Enumerator{name = name, value = value}, type_id)
}

ast_add_declarator :: proc(ast: ^Ast, span: Span, pointer: List, direct: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, Declarator{pointer = pointer, direct = direct}, type_id)
}

ast_add_pointer_level :: proc(ast: ^Ast, span: Span, qualifiers: TypeQualifiers, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, PointerLevel{qualifiers = qualifiers}, type_id)
}

ast_add_ident_declarator :: proc(ast: ^Ast, span: Span, name: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IdentDeclarator{name = name}, type_id)
}

ast_add_paren_declarator :: proc(ast: ^Ast, span: Span, inner: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ParenDeclarator{inner = inner}, type_id)
}

ast_add_array_declarator :: proc(ast: ^Ast, span: Span, element: NodeId, qualifiers: TypeQualifiers, is_static: bool, is_star: bool, size: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ArrayDeclarator{element = element, qualifiers = qualifiers, is_static = is_static, is_star = is_star, size = size}, type_id)
}

ast_add_func_declarator :: proc(ast: ^Ast, span: Span, result: NodeId, params: List, is_variadic: bool, old_names: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, FuncDeclarator{result = result, params = params, is_variadic = is_variadic, old_names = old_names}, type_id)
}

ast_add_param_decl :: proc(ast: ^Ast, span: Span, specs: DeclSpecs, declarator: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ParamDecl{specs = specs, declarator = declarator}, type_id)
}

ast_add_name :: proc(ast: ^Ast, span: Span, name: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, Name{name = name}, type_id)
}

ast_add_type_name :: proc(ast: ^Ast, span: Span, specs: DeclSpecs, declarator: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, TypeName{specs = specs, declarator = declarator}, type_id)
}

ast_add_init_list :: proc(ast: ^Ast, span: Span, items: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, InitList{items = items}, type_id)
}

ast_add_init_item :: proc(ast: ^Ast, span: Span, designators: List, value: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, InitItem{designators = designators, value = value}, type_id)
}

ast_add_index_designator :: proc(ast: ^Ast, span: Span, index: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IndexDesignator{index = index}, type_id)
}

ast_add_field_designator :: proc(ast: ^Ast, span: Span, name: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, FieldDesignator{name = name}, type_id)
}

ast_add_labeled_stmt :: proc(ast: ^Ast, span: Span, label: string, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, LabeledStmt{label = label, body = body}, type_id)
}

ast_add_case_stmt :: proc(ast: ^Ast, span: Span, value: Expr, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CaseStmt{value = value, body = body}, type_id)
}

ast_add_default_stmt :: proc(ast: ^Ast, span: Span, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, DefaultStmt{body = body}, type_id)
}

ast_add_compound_stmt :: proc(ast: ^Ast, span: Span, items: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CompoundStmt{items = items}, type_id)
}

ast_add_expr_stmt :: proc(ast: ^Ast, span: Span, expr: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ExprStmt{expr = expr}, type_id)
}

ast_add_if_stmt :: proc(ast: ^Ast, span: Span, cond: Expr, then_body: Stmt, else_body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IfStmt{cond = cond, then_body = then_body, else_body = else_body}, type_id)
}

ast_add_switch_stmt :: proc(ast: ^Ast, span: Span, cond: Expr, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, SwitchStmt{cond = cond, body = body}, type_id)
}

ast_add_while_stmt :: proc(ast: ^Ast, span: Span, cond: Expr, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, WhileStmt{cond = cond, body = body}, type_id)
}

ast_add_do_while_stmt :: proc(ast: ^Ast, span: Span, body: Stmt, cond: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, DoWhileStmt{body = body, cond = cond}, type_id)
}

ast_add_for_stmt :: proc(ast: ^Ast, span: Span, init: NodeId, cond: Expr, step: Expr, body: Stmt, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ForStmt{init = init, cond = cond, step = step, body = body}, type_id)
}

ast_add_goto_stmt :: proc(ast: ^Ast, span: Span, label: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, GotoStmt{label = label}, type_id)
}

ast_add_continue_stmt :: proc(ast: ^Ast, span: Span, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ContinueStmt{}, type_id)
}

ast_add_break_stmt :: proc(ast: ^Ast, span: Span, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, BreakStmt{}, type_id)
}

ast_add_return_stmt :: proc(ast: ^Ast, span: Span, value: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ReturnStmt{value = value}, type_id)
}

ast_add_ident_expr :: proc(ast: ^Ast, span: Span, name: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IdentExpr{name = name}, type_id)
}

ast_add_int_literal :: proc(ast: ^Ast, span: Span, value: u64, base: IntBase, suffix: IntSuffix, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IntLiteral{value = value, base = base, suffix = suffix}, type_id)
}

ast_add_float_literal :: proc(ast: ^Ast, span: Span, text: string, suffix: FloatSuffix, imaginary := false, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, FloatLiteral{text = text, suffix = suffix, imaginary = imaginary}, type_id)
}

ast_add_char_literal :: proc(ast: ^Ast, span: Span, prefix: EncodingPrefix, value: u32, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CharLiteral{prefix = prefix, value = value}, type_id)
}

ast_add_string_literal :: proc(ast: ^Ast, span: Span, prefix: EncodingPrefix, value: string, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, StringLiteral{prefix = prefix, value = value}, type_id)
}

ast_add_paren_expr :: proc(ast: ^Ast, span: Span, inner: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ParenExpr{inner = inner}, type_id)
}

ast_add_generic_expr :: proc(ast: ^Ast, span: Span, controlling: Expr, associations: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, GenericExpr{controlling = controlling, associations = associations}, type_id)
}

ast_add_generic_assoc :: proc(ast: ^Ast, span: Span, type: NodeId, value: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, GenericAssoc{type = type, value = value}, type_id)
}

ast_add_index_expr :: proc(ast: ^Ast, span: Span, array: Expr, index: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, IndexExpr{array = array, index = index}, type_id)
}

ast_add_call_expr :: proc(ast: ^Ast, span: Span, callee: Expr, args: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CallExpr{callee = callee, args = args}, type_id)
}

ast_add_member_expr :: proc(ast: ^Ast, span: Span, object: Expr, name: string, is_arrow: bool, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, MemberExpr{object = object, name = name, is_arrow = is_arrow}, type_id)
}

ast_add_unary_expr :: proc(ast: ^Ast, span: Span, op: UnaryOp, operand: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, UnaryExpr{op = op, operand = operand}, type_id)
}

ast_add_va_start_expr :: proc(ast: ^Ast, span: Span, ap: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, VaStartExpr{ap = ap}, type_id)
}

ast_add_va_arg_expr :: proc(ast: ^Ast, span: Span, ap: Expr, type: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, VaArgExpr{ap = ap, type = type}, type_id)
}

ast_add_va_end_expr :: proc(ast: ^Ast, span: Span, ap: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, VaEndExpr{ap = ap}, type_id)
}

ast_add_strlen_expr :: proc(ast: ^Ast, span: Span, string: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, StrlenExpr{string = string}, type_id)
}

ast_add_types_compatible_expr :: proc(ast: ^Ast, span: Span, first, second: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, TypesCompatibleExpr{first = first, second = second}, type_id)
}

ast_add_trap_expr :: proc(ast: ^Ast, span: Span, unreachable: bool, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, TrapExpr{unreachable = unreachable}, type_id)
}

ast_add_memory_builtin_expr :: proc(ast: ^Ast, span: Span, kind: MemoryBuiltin, to, from, count: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, MemoryBuiltinExpr{kind = kind, to = to, from = from, count = count}, type_id)
}

ast_add_bit_builtin_expr :: proc(ast: ^Ast, span: Span, kind: BitBuiltin, width: int, operand: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, BitBuiltinExpr{kind = kind, width = width, operand = operand}, type_id)
}

ast_add_complex_expr :: proc(ast: ^Ast, span: Span, real, imaginary: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, ComplexExpr{real = real, imaginary = imaginary}, type_id)
}

ast_add_alloca_expr :: proc(ast: ^Ast, span: Span, size: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, AllocaExpr{size = size}, type_id)
}

ast_add_offsetof_expr :: proc(ast: ^Ast, span: Span, type_name: NodeId, designator: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, OffsetOfExpr{type = type_name, designator = designator}, type_id)
}

ast_add_sizeof_expr :: proc(ast: ^Ast, span: Span, operand: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, SizeofExpr{operand = operand}, type_id)
}

ast_add_sizeof_type_expr :: proc(ast: ^Ast, span: Span, type: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, SizeofTypeExpr{type = type}, type_id)
}

ast_add_alignof_expr :: proc(ast: ^Ast, span: Span, type: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, AlignofExpr{type = type}, type_id)
}

ast_add_cast_expr :: proc(ast: ^Ast, span: Span, type: NodeId, operand: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CastExpr{type = type, operand = operand}, type_id)
}

ast_add_binary_expr :: proc(ast: ^Ast, span: Span, op: BinaryOp, left: Expr, right: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, BinaryExpr{op = op, left = left, right = right}, type_id)
}

ast_add_assign_expr :: proc(ast: ^Ast, span: Span, op: AssignOp, target: Expr, value: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, AssignExpr{op = op, target = target, value = value}, type_id)
}

ast_add_cond_expr :: proc(ast: ^Ast, span: Span, cond: Expr, then_expr: Expr, else_expr: Expr, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CondExpr{cond = cond, then_expr = then_expr, else_expr = else_expr}, type_id)
}

ast_add_comma_expr :: proc(ast: ^Ast, span: Span, exprs: List, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CommaExpr{exprs = exprs}, type_id)
}

ast_add_compound_literal :: proc(ast: ^Ast, span: Span, type: NodeId, init: NodeId, type_id := TYPE_NONE) -> NodeId {
	return ast_add(ast, span, CompoundLiteral{type = type, init = init}, type_id)
}

// declaration_is_thread_local says whether an object a declaration introduces is
// found through the thread pointer: "_Thread_local", with or without a storage
// class beside it.
declaration_is_thread_local :: proc(specs: DeclSpecs) -> bool {
	return specs.thread_local || specs.storage == .ThreadLocal
}
