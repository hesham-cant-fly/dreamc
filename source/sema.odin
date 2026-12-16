package main

import "core:fmt"

// Semantic analysis (ISO/IEC 9899:2011 6.2 and 6.7): turns the names of the
// tree into symbols, gives every declaration and expression a type, and reports
// what does not make sense.
//
// The types are the interned ones of types.odin, so a type is a TypeId. Every
// expression node gets its type in Node.type, which later phases read.
//
// Scopes are the C ones: file scope, block scope, function prototype scope and
// the scope of a struct or union body. Symbols live in one flat array and a
// scope is a map from name to SymbolId, innermost last.

SymbolKind :: enum {
	Variable,
	Parameter,
	Function,
	Typedef,
	Enumerator,
}

SymbolId :: distinct u32

// A goto waiting for the label it jumps to, matched once the body was seen.
Goto :: struct {
	label: StringId,
	node:  NodeId,
	// The variable length arrays in scope where the jump stands: a jump may not
	// enter the scope of one it is outside of (6.8.6.1p1).
	vlas: []SymbolId,
}

Label :: struct {
	node: NodeId,
	vlas: []SymbolId,
}

NO_SYMBOL :: SymbolId(max(u32))

Symbol :: struct {
	name:    StringId,
	kind:    SymbolKind,
	type:    TypeId,
	// The node that declared it: a declarator, a struct type or an enumerator.
	decl:    NodeId,
	storage: StorageClass,
	// Functions and variables: true once a definition was seen.
	defined: bool,
	// Variables: true when the object lives for the whole program, at file scope or
	// declared static. Its initial value has to be a constant (6.7.8p4).
	static_storage: bool,
	// Enumerators: the value.
	value:   i64,
	// The alignment the object was asked for with _Alignas, or 0 for the one its
	// type gives it (6.7.5).
	alignment: u64,
	// True when this symbol is __func__, which holds the name of the function in
	// link_name: it has no place in the frame and no declaration of its own, and
	// each backend hands back the address of the string (6.4.2.2).
	function_name: bool,
	// An object with static storage duration declared inside a block: it is
	// emitted under a name of its own, and it is not a local.
	block_static: bool,
	link_name:    StringId,
}

Sema :: struct {
	ast:   ^Ast,
	pool:  ^Pool,
	diags: ^Diagnostics,
	// The symbols, in declaration order.
	symbols: [dynamic]Symbol,
	// One map per open scope, innermost last.
	scopes:  [dynamic]map[StringId]SymbolId,
	// The type each type name was worked out to, so that a later phase asking again
	// gets the answer the checker gave instead of checking the name a second time:
	// the bound of a variable length array names an object that is only in scope
	// while the function runs.
	type_names: map[NodeId]TypeId,
	// Tags (struct, union and enum names) share one namespace in C, and one
	// table for the whole file is enough for now.
	tags:    map[StringId]TypeId,
	// The function whose body is being checked, for 'return'.
	function: SymbolId,
	// How many loops and switches enclose the statement being checked.
	loops:    int,
	switches: int,
	// True while the operand of sizeof is being checked, where some errors are
	// not errors (an incomplete type is fine there).
	in_sizeof: bool,
	// The labels of the function being checked, and its gotos, which are
	// matched once the whole body was seen.
	labels: map[StringId]Label,
	gotos:  [dynamic]Goto,
	// The variable length arrays whose scope is open, and where each scope began,
	// so that leaving a block forgets the ones it declared.
	vla_scope: [dynamic]SymbolId,
	vla_marks: [dynamic]int,
	// How many static objects declared in blocks have been named.
	static_count: int,
	// The case values and the default of every switch being checked, innermost
	// last: one switch may not repeat a value and may have only one default.
	switch_labels: [dynamic]SwitchLabels,
}

sema_init :: proc(s: ^Sema, ast: ^Ast, pool: ^Pool, diags: ^Diagnostics) {
	s.ast = ast
	s.pool = pool
	s.diags = diags
	s.symbols = make([dynamic]Symbol)
	s.scopes = make([dynamic]map[StringId]SymbolId)
	s.type_names = make(map[NodeId]TypeId)
	s.tags = make(map[StringId]TypeId)
	s.labels = make(map[StringId]Label)
	s.gotos = make([dynamic]Goto)
	s.vla_scope = make([dynamic]SymbolId)
	s.vla_marks = make([dynamic]int)
	s.function = NO_SYMBOL
	sema_push_scope(s)
	sema_declare_builtin_types(s)
}

sema_destroy :: proc(s: ^Sema) {
	for scope in s.scopes {
		delete(scope)
	}
	delete(s.scopes)
	delete(s.type_names)
	delete(s.symbols)
	delete(s.tags)
	for _, label in s.labels {
		delete(label.vlas)
	}
	delete(s.labels)
	for jump in s.gotos {
		delete(jump.vlas)
	}
	delete(s.gotos)
	delete(s.vla_scope)
	delete(s.vla_marks)
	for state in s.switch_labels {
		delete(state.values)
	}
	delete(s.switch_labels)
	s^ = {}
}

// sema_check checks the whole file and frees what it built. It returns false
// when an error was reported.
sema_check :: proc(s: ^Sema, ast: ^Ast, pool: ^Pool, diags: ^Diagnostics) -> bool {
	ok := sema_run(s, ast, pool, diags)
	sema_destroy(s)
	return ok
}

// sema_run checks the whole file and keeps the symbols, which code generation
// reads afterwards. The caller frees the Sema with sema_destroy.
sema_run :: proc(s: ^Sema, ast: ^Ast, pool: ^Pool, diags: ^Diagnostics) -> bool {
	sema_init(s, ast, pool, diags)
	unit := ast.nodes[ast.root].data.(TranslationUnit)
	// The declarations are read one at a time by index rather than through a slice:
	// checking one can add nodes, adding a node can move the list array, and a slice
	// taken before that would then name whatever moved into its place.
	for index in 0 ..< unit.decls.count {
		sema_external_declaration(s, ast.lists[unit.decls.start + index])
	}
	return !diag_has_errors(diags)
}

// ---------------------------------------------------------------------------
// Scopes and symbols
// ---------------------------------------------------------------------------

sema_push_scope :: proc(s: ^Sema) {
	append(&s.scopes, make(map[StringId]SymbolId))
	append(&s.vla_marks, len(s.vla_scope))
}

sema_pop_scope :: proc(s: ^Sema) {
	if len(s.scopes) == 0 {
		return
	}
	delete(s.scopes[len(s.scopes) - 1])
	pop(&s.scopes)
	// A variable length array declared in the block goes out of scope with it.
	if len(s.vla_marks) > 0 {
		mark := s.vla_marks[len(s.vla_marks) - 1]
		if mark <= len(s.vla_scope) {
			resize(&s.vla_scope, mark)
		}
		pop(&s.vla_marks)
	}
}

// sema_lookup finds a symbol by name, innermost scope first.
sema_lookup :: proc(s: ^Sema, name: StringId) -> SymbolId {
	for i := len(s.scopes) - 1; i >= 0; i -= 1 {
		if id, ok := s.scopes[i][name]; ok {
			return id
		}
	}
	return NO_SYMBOL
}

// sema_define adds a symbol to the innermost scope and reports a name that is
// already taken there.
sema_define :: proc(s: ^Sema, symbol: Symbol) -> SymbolId {
	scope := &s.scopes[len(s.scopes) - 1]
	if existing, ok := scope[symbol.name]; ok {
		if sema_repeatable(s, symbol, s.symbols[existing]) {
			return existing
		}
		sema_redeclaration_error(s, symbol, s.symbols[existing])
		return NO_SYMBOL
	}
	id := SymbolId(len(s.symbols))
	append(&s.symbols, symbol)
	scope[symbol.name] = id
	return id
}

// sema_repeatable says whether declaring a name again with the same type is
// allowed, which C is for a function: its prototype may be written more than once.
sema_repeatable :: proc(s: ^Sema, symbol, existing: Symbol) -> bool {
	if symbol.kind != .Function || existing.kind != .Function {
		return false
	}
	if symbol.type == TYPE_NONE || existing.type == TYPE_NONE {
		return false
	}
	return type_same_unqualified(&s.pool.types, symbol.type, existing.type)
}

// sema_redeclaration_error reports a name that is taken in the same scope, naming
// the two types when they are not the same one.
sema_redeclaration_error :: proc(s: ^Sema, symbol, existing: Symbol) {
	name := sema_name(s, symbol.name)
	types := &s.pool.types
	if symbol.type != TYPE_NONE && existing.type != TYPE_NONE && !type_same_unqualified(types, symbol.type, existing.type) {
		sema_error_at_decl(s, symbol.decl, "'%s' is declared twice in this scope, as %s and as %s", name,
			type_string(s, existing.type), type_string(s, symbol.type))
		return
	}
	sema_error_at_decl(s, symbol.decl, "'%s' is already declared in this scope", name)
}

// sema_completes_array says whether a declaration gives an array the size another
// declaration left unknown, which makes the two one object of that size (6.2.7).
sema_completes_array :: proc(s: ^Sema, previous, declared: TypeId) -> bool {
	types := &s.pool.types
	before, was_array := types_get(types, type_strip_atomic(types, previous)).data.(ArrayType)
	after, is_array := types_get(types, type_strip_atomic(types, declared)).data.(ArrayType)
	if !was_array || !is_array || before.kind != .Incomplete || after.kind != .Fixed {
		return false
	}
	return before.element == after.element
}

sema_symbol :: proc(s: ^Sema, id: SymbolId) -> ^Symbol {
	assert(id != NO_SYMBOL && int(id) < len(s.symbols))
	return &s.symbols[id]
}

// sema_name is pool_string for a StringId, which keeps the rules short.
sema_name :: proc(s: ^Sema, id: StringId) -> string {
	return pool_string(s.pool, id)
}

// sema_span is where a node is, for diagnostics.
sema_span :: proc(s: ^Sema, id: NodeId) -> Span {
	if id == NULL_NODE {
		return Span{}
	}
	return ast_span(s.ast, id)
}

sema_error_at_decl :: proc(s: ^Sema, id: NodeId, format: string, args: ..any) {
	diag_error(s.diags, sema_span(s, id), format, ..args)
}

sema_error :: proc(s: ^Sema, id: NodeId, format: string, args: ..any) {
	sema_error_at_decl(s, id, format, ..args)
}

// sema_warning reports something a program does that C has no room for but that
// every compiler accepts, so the program is still made.
sema_warning :: proc(s: ^Sema, id: NodeId, format: string, args: ..any) {
	diag_warning(s.diags, sema_span(s, id), format, ..args)
}

// ---------------------------------------------------------------------------
// Declarations
// ---------------------------------------------------------------------------

// sema_external_declaration checks one item of the file: a function definition,
// a declaration or a static assertion.
sema_external_declaration :: proc(s: ^Sema, decl: NodeId) {
	#partial switch data in s.ast.nodes[decl].data {
	case FunctionDef:
		sema_function_definition(s, decl, data)
	case Declaration:
		sema_declaration(s, data)
	case StaticAssert:
		sema_static_assert(s, data)
	}
}

// sema_declaration checks a declaration and defines its names.
sema_declaration :: proc(s: ^Sema, declaration: Declaration) {
	base := sema_specs_type(s, declaration.specs)
	for __index in 0 ..< (declaration.items).count {
		item := ast_list_index(s.ast, declaration.items, __index)
		sema_declared_item(s, declaration, item, base)
	}
}

// sema_declared_item checks one declarator of a declaration and defines the name
// it declares.
@(private = "file")
sema_declared_item :: proc(s: ^Sema, declaration: Declaration, item: NodeId, base: TypeId) {
	init_declarator := s.ast.nodes[item].data.(InitDeclarator)
	declarator := init_declarator.declarator
	type_id := declared_type(s, base, init_declarator)
	if declaration.specs.storage == .Typedef {
		if alignments := ast_list(s.ast, declaration.specs.alignments); len(alignments) > 0 {
			sema_error(s, alignments[0], "a typedef cannot ask for an alignment")
		}
		sema_define_typedef(s, declarator, type_id)
		return
	}
	name, has_name := declarator_name(s.ast, s.pool, declarator)
	if !has_name {
		return // A declaration with no name declares nothing, as in "struct S;".
	}
	id := sema_define_symbol(s, name, type_id, declarator, declaration.specs.storage, init_declarator.init != NULL_NODE)
	if id != NO_SYMBOL {
		// A declaration may repeat another one, and the strictest alignment any of
		// them asks for is the one the object gets (6.7.5, 6.2.7).
		alignment := sema_alignment_object(s, declaration, type_id, !s.symbols[id].static_storage)
		s.symbols[id].alignment = max(s.symbols[id].alignment, alignment)
	}
	// A tentative definition with internal linkage may not have an incomplete type:
	// nothing else can complete it later, since no other translation unit sees it
	// (6.9.2p3).
	if id != NO_SYMBOL && init_declarator.init == NULL_NODE && s.symbols[id].static_storage && declaration.specs.storage == .Static {
		if !type_is_complete(&s.pool.types, type_id) {
			sema_error(s, declarator, "a static object declared without a value must have a complete type, and %s is not", type_string(s, type_id))
		}
	}
	sema_check_vla(s, id, item, type_id, declaration.specs.storage, init_declarator.init != NULL_NODE)
	if init_declarator.init != NULL_NODE {
		sema_initializer(s, id, type_id, init_declarator.init)
	}
}

// sema_variably_modified says whether a type is one whose size is only known while
// the program runs: a variable length array, an array or pointer of one, or a
// function taking one (6.7.6p3, 6.10.8.3).
sema_variably_modified :: proc(types: ^Types, type_id: TypeId) -> bool {
	#partial switch data in types_get(types, type_strip_atomic(types, type_id)).data {
	case ArrayType:
		return data.kind == .Variable || sema_variably_modified(types, data.element)
	case PointerType:
		return sema_variably_modified(types, data.pointee)
	case FunctionType:
		for param in types_params(types, data) {
			if sema_variably_modified(types, param) {
				return true
			}
		}
	}
	return false
}

// sema_check_vla reports a variable length array that is initialized, or that has
// static storage: C allows neither, since its size is only known while the block
// runs (6.7.8p3, 6.7.9p2).
sema_check_vla :: proc(s: ^Sema, id: SymbolId, node: NodeId, type_id: TypeId, storage: StorageClass, has_init: bool) {
	types := &s.pool.types
	if !sema_variably_modified(types, type_id) {
		return
	}
	// An object whose size is only known while the block runs is in scope from
	// here on, which a jump into its scope has to know about (6.8.6.1p1).
	if id != NO_SYMBOL && len(s.scopes) > 1 {
		append(&s.vla_scope, id)
	}
	array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
	if !is_array || array.kind != .Variable {
		return
	}
	if has_init {
		sema_error(s, node, "a variable length array can not have an initial value")
	}
	if storage == .Static || len(s.scopes) == 1 {
		sema_error(s, node, "a variable length array can not have static storage duration")
	}
}

// declared_type returns the type one declarator gives, with an array of unknown
// size completed by its initializer.
@(private = "file")
declared_type :: proc(s: ^Sema, base: TypeId, init_declarator: InitDeclarator) -> TypeId {
	type_id := sema_declarator_type(s, base, init_declarator.declarator)
	if init_declarator.init != NULL_NODE {
		return sema_complete_array(s, type_id, init_declarator.init)
	}
	return type_id
}

// sema_define_symbol defines the name of a declarator, or finds the earlier
// declaration that it repeats.
@(private = "file")
sema_define_symbol :: proc(s: ^Sema, name: StringId, type_id: TypeId, declarator: NodeId, storage: StorageClass, has_init: bool) -> SymbolId {
	symbol := Symbol {
		name           = name,
		kind           = type_is_function(&s.pool.types, type_id) ? .Function : .Variable,
		type           = type_id,
		decl           = declarator,
		storage        = storage,
		static_storage = len(s.scopes) == 1 || storage == .Static,
	}
	// "extern int x;" inside a block refers to the x declared at file scope; it
	// does not make a new object (6.2.2p4).
	if storage == .Extern && len(s.scopes) > 1 {
		if outer := sema_lookup_outer(s, name); outer != NO_SYMBOL && s.symbols[outer].static_storage {
			return outer
		}
	}
	// An object with static storage duration declared in a block lives on its own,
	// so it is emitted under a name of its own (6.2.4p3).
	if storage == .Static && len(s.scopes) > 1 {
		symbol.block_static = true
		symbol.link_name = sema_static_name(s, name)
	}
	if existing, redeclared := sema_redeclaration(s, symbol, has_init); redeclared {
		return existing
	}
	id := sema_define(s, symbol)
	// An object with an initial value is defined, not just declared.
	if id != NO_SYMBOL && has_init {
		s.symbols[id].defined = true
	}
	return id
}

// sema_alignment is the alignment an _Alignas asks for: the alignment of a type
// name, or a constant that is a power of two, and it may not be weaker than the
// alignment the type needs on its own (6.7.5).
sema_alignment :: proc(s: ^Sema, node: NodeId, type_id: TypeId) -> u64 {
	natural := type_align(&s.pool.types, type_id)
	if _, is_type_name := s.ast.nodes[node].data.(TypeName); is_type_name {
		requested := type_align(&s.pool.types, sema_type_name_type(s, node))
		if requested < natural {
			sema_error(s, node, "the alignment is weaker than the one the type needs")
			return natural
		}
		return requested
	}
	value, ok := sema_constant(s, node)
	if !ok || value <= 0 || u64(value) & (u64(value) - 1) != 0 {
		sema_error(s, node, "an alignment must be a positive power of two")
		return natural
	}
	if u64(value) < natural {
		sema_error(s, node, "the alignment is weaker than the one the type needs")
		return natural
	}
	return u64(value)
}

// sema_alignment_object is the alignment an object is declared with, after the
// declaration has been checked for the shapes an alignment may not be given to
// (6.7.5p2). It is 0 when the declaration asked for none, and the object keeps
// the alignment of its type.
sema_alignment_object :: proc(s: ^Sema, declaration: Declaration, type_id: TypeId, is_automatic: bool) -> u64 {
	nodes := ast_list(s.ast, declaration.specs.alignments)
	if len(nodes) == 0 {
		return 0
	}
	if type_is_function(&s.pool.types, type_id) {
		sema_error(s, nodes[0], "a function cannot ask for an alignment")
		return 0
	}
	if declaration.specs.storage == .Register {
		sema_error(s, nodes[0], "an object declared register cannot ask for an alignment")
		return 0
	}
	// More than one specifier is allowed, and the strictest of them is the one the
	// object gets (6.7.5p5).
	alignment: u64 = 0
	for node in nodes {
		alignment = max(alignment, sema_alignment(s, node, type_id))
	}
	_ = is_automatic
	return alignment
}

// sema_static_name is the name a static object declared in a block is emitted
// under: the name it was given and a number, so two blocks may use the same one.
sema_static_name :: proc(s: ^Sema, name: StringId) -> StringId {
	s.static_count += 1
	text := fmt.tprintf("%s.%d", pool_string(s.pool, name), s.static_count)
	return pool_intern_string(s.pool, text)
}

// sema_lookup_outer is the symbol a name has outside the innermost block, which is
// what a block-scope "extern" declaration refers to.
sema_lookup_outer :: proc(s: ^Sema, name: StringId) -> SymbolId {
	for index := len(s.scopes) - 2; index >= 0; index -= 1 {
		if id, found := s.scopes[index][name]; found {
			return id
		}
	}
	return NO_SYMBOL
}

// sema_define_typedef defines the name a typedef declares.
sema_define_typedef :: proc(s: ^Sema, declarator: NodeId, type_id: TypeId) {
	name, has_name := declarator_name(s.ast, s.pool, declarator)
	if !has_name {
		sema_error(s, declarator, "a typedef needs a name")
		return
	}
	sema_define(s, Symbol{name = name, kind = .Typedef, type = type_id, decl = declarator})
}

// sema_function_definition checks a function definition: its type, its
// parameters and its body.
// sema_declare_old_parameters declares the parameters of an old style (K&R)
// definition: the names in the parameter list take the types of the declarations
// between that list and the body, and int when there is no declaration for one
// (6.9.1). It says whether the definition was old style, so that the usual
// parameter declarations are skipped for it.
@(private = "file")
sema_declare_old_parameters :: proc(s: ^Sema, function: FunctionDef) -> bool {
	node := sema_function_declarator(s, function.declarator)
	if node == NULL_NODE {
		return false
	}
	old := s.ast.nodes[node].data.(FuncDeclarator)
	names := ast_list(s.ast, old.old_names)
	if len(names) == 0 {
		return false
	}
	for name_node in names {
		name := s.ast.nodes[name_node].data.(Name).name
		// A K&R parameter may be declared narrower than the type its argument
		// arrives as (a char, or a float): the value is converted on entry, which
		// is what the parameter's own type says.
		sema_define(s, Symbol{
			name = pool_intern_string(s.pool, name),
			kind = .Parameter,
			type = sema_old_parameter_type(s, function.old_decls, name),
			decl = name_node,
		})
	}
	return true
}

// sema_old_parameter_type is the type an old style parameter was given before
// the body, or int when it was not declared.
@(private = "file")
sema_old_parameter_type :: proc(s: ^Sema, old_decls: List, name: string) -> TypeId {
	for __index in 0 ..< (old_decls).count {
		declaration_node := ast_list_index(s.ast, old_decls, __index)
		declaration, is_declaration := s.ast.nodes[declaration_node].data.(Declaration)
		if !is_declaration {
			continue
		}
		for __index in 0 ..< (declaration.items).count {
			item := ast_list_index(s.ast, declaration.items, __index)
			init_declarator := s.ast.nodes[item].data.(InitDeclarator)
			declared, has_name := declarator_name(s.ast, s.pool, init_declarator.declarator)
			if has_name && pool_string(s.pool, declared) == name {
				base := sema_specs_type(s, declaration.specs)
				return type_decay(&s.pool.types, sema_declarator_type(s, base, init_declarator.declarator))
			}
		}
	}
	return TYPE_INT
}

sema_function_definition :: proc(s: ^Sema, node: NodeId, function: FunctionDef) {
	base := sema_specs_type(s, function.specs)
	type_id := sema_declarator_type(s, base, function.declarator)
	name, has_name := declarator_name(s.ast, s.pool, function.declarator)
	if !has_name {
		sema_error(s, node, "a function definition needs a name")
		return
	}
	if !type_is_function(&s.pool.types, type_id) {
		sema_error(s, function.declarator, "'%s' is defined as a function but has type %s", sema_name(s, name), type_string(s, type_id))
		return
	}
	sema_function_definition_specs(s, function)
	type_id = sema_function_definition_type(s, function, type_id)
	sema_function_body(s, function, name, type_id)
}

// sema_function_definition_specs checks what a function definition may say about
// itself: it cannot ask for an alignment, and its storage is only extern or static
// (6.9.1p2).
@(private = "file")
sema_function_definition_specs :: proc(s: ^Sema, function: FunctionDef) {
	if alignments := ast_list(s.ast, function.specs.alignments); len(alignments) > 0 {
		sema_error(s, alignments[0], "a function cannot ask for an alignment")
	}
	if function.specs.storage == .Typedef || function.specs.storage == .Auto || function.specs.storage == .Register {
		sema_error(s, function.declarator, "a function definition may only be 'extern' or 'static'")
	}
}

// sema_function_definition_type checks that the return type and every parameter are
// complete, which a definition is where C asks about it (6.9.1p3, 6.7.5.3p4), and
// hands back the type of the function. An old style parameter arrives as the type
// it is promoted to (6.5.2.2), so the type of the definition says that even though
// the parameter itself keeps the type it was declared with.
@(private = "file")
sema_function_definition_type :: proc(s: ^Sema, function: FunctionDef, type_id: TypeId) -> TypeId {
	function_type := s.pool.types.types[type_id].data.(FunctionType)
	if result := type_strip_atomic(&s.pool.types, function_type.result); !type_is_complete(&s.pool.types, result) && !type_is_void(&s.pool.types, result) {
		sema_error(s, function.declarator, "the return type of a definition must be complete, and %s is not", type_string(s, function_type.result))
	}
	for param in types_params(&s.pool.types, function_type) {
		if !type_is_complete(&s.pool.types, param) {
			sema_error(s, function.declarator, "a parameter of a definition must be complete, and %s is not", type_string(s, param))
		}
	}
	if declarator := sema_function_declarator(s, function.declarator); declarator != NULL_NODE {
		if old := s.ast.nodes[declarator].data.(FuncDeclarator); len(ast_list(s.ast, old.old_names)) > 0 {
			return sema_promote_old_parameters(s, function_type)
		}
	}
	return type_id
}

// sema_function_body declares the function, then its parameters, and checks the
// body in the scope they are declared in.
@(private = "file")
sema_function_body :: proc(s: ^Sema, function: FunctionDef, name: StringId, type_id: TypeId) {
	id := sema_declare_function(s, name, type_id, function.declarator)
	if id == NO_SYMBOL {
		return
	}
	if s.symbols[id].defined {
		sema_error(s, function.declarator, "'%s' is defined twice", sema_name(s, name))
		return
	}
	s.symbols[id].defined = true
	s.function = id
	sema_push_scope(s)
	sema_define_function_name(s, function, name)
	if !sema_declare_old_parameters(s, function) {
		sema_declare_parameters(s, function.declarator, type_id)
		// The type of a parameter is built in the scope of the parameter list, so a
		// bound of a variable length array names a parameter of that list. The body
		// declares parameters of its own, and those are the ones with a place in the
		// frame, so the bounds are checked again here (6.7.5.2, 6.7.6.2p6).
		sema_recheck_parameter_bounds(s, type_id)
	}
	sema_statement(s, function.body)
	sema_check_gotos(s)
	sema_pop_scope(s)
	s.function = NO_SYMBOL
}

// sema_promote_old_parameters is the type of an old style definition, whose
// parameters arrive as the types they are promoted to: a char or a short as an
// int, and a float as a double (6.5.2.2, 6.9.1).
sema_promote_old_parameters :: proc(s: ^Sema, function: FunctionType) -> TypeId {
	params := types_params(&s.pool.types, function)
	promoted := make([]TypeId, len(params), context.temp_allocator)
	for param, index in params {
		promoted[index] = sema_promote(s, NULL_NODE, param)
		// A float parameter arrives as a double (6.5.2.2).
		if float, is_float := types_get(&s.pool.types, type_strip_atomic(&s.pool.types, promoted[index])).data.(FloatType); is_float && float.kind == .Float {
			promoted[index] = TYPE_DOUBLE
		}
	}
	return types_add_function(&s.pool.types, function.result, promoted, function.is_variadic, function.has_prototype)
}

// sema_declare_function defines a function name, or checks that a redeclaration
// agrees with the one already there.
sema_declare_function :: proc(s: ^Sema, name: StringId, type_id: TypeId, declarator: NodeId) -> SymbolId {
	existing := sema_lookup(s, name)
	if existing != NO_SYMBOL {
		if !type_same_unqualified(&s.pool.types, s.symbols[existing].type, type_id) {
			sema_error(s, declarator, "'%s' is declared with a different type", sema_name(s, name))
			return NO_SYMBOL
		}
		return existing
	}
	return sema_define(s, Symbol{
		name = name,
		kind = .Function,
		type = type_id,
		decl = declarator,
	})
}

// sema_define_function_name declares __func__ in the body of a definition, where C
// declares it as a static array of const char holding the function's name
// (6.4.2.2). It is a symbol and nothing else: no declaration is built for it, so
// the tree keeps only what the source wrote, and the backends hand back the
// address of the string when the name is used.
sema_define_function_name :: proc(s: ^Sema, function: FunctionDef, name: StringId) {
	text := pool_string(s.pool, name)
	element := types_qualified(&s.pool.types, TYPE_CHAR, TypeQualifiers{.Const})
	sema_define(s, Symbol{
		name = pool_intern_string(s.pool, "__func__"),
		kind = .Variable,
		type = types_add_array(&s.pool.types, element, u64(len(text)) + 1),
		decl = function.declarator,
		link_name = name,
		function_name = true,
	})
}

// sema_recheck_parameter_bounds checks the bound of every variable length array
// that a parameter's type holds again, in the scope of the body.
sema_recheck_parameter_bounds :: proc(s: ^Sema, function_type: TypeId) {
	types := &s.pool.types
	function := types.types[function_type].data.(FunctionType)
	for param in types_params(types, function) {
		sema_recheck_bounds(s, param)
	}
}

// sema_recheck_bounds follows a type to the variable length arrays inside it and
// checks each bound again, which is what makes a bound name the parameter of the
// body rather than the one the parameter list declared.
@(private = "file")
sema_recheck_bounds :: proc(s: ^Sema, type_id: TypeId) {
	types := &s.pool.types
	found := types_get(types, type_strip_atomic(types, type_id))
	#partial switch data in found.data {
	case ArrayType:
		if data.kind == .Variable && data.bound != NULL_NODE {
			sema_value(s, data.bound)
		}
		sema_recheck_bounds(s, data.element)
	case PointerType:
		sema_recheck_bounds(s, data.pointee)
	}
}

// sema_declare_parameters defines the parameters of a function in the scope of
// its body.
sema_declare_parameters :: proc(s: ^Sema, declarator: NodeId, function_type: TypeId) {
	node := sema_function_declarator(s, declarator)
	if node == NULL_NODE {
		return
	}
	function := s.ast.nodes[node].data.(FuncDeclarator)
	params := ast_list(s.ast, function.params)
	types := types_params(&s.pool.types, s.pool.types.types[function_type].data.(FunctionType))
	for param, i in params {
		param_decl := s.ast.nodes[param].data.(ParamDecl)
		name, has_name := declarator_name(s.ast, s.pool, param_decl.declarator)
		if !has_name {
			continue
		}
		type_id := types[i]
		// A parameter of array or function type is a pointer (6.7.5.3).
		type_id = type_decay(&s.pool.types, type_id)
		sema_define(s, Symbol{
			name = name,
			kind = .Parameter,
			type = type_id,
			decl = param_decl.declarator,
		})
	}
}

// sema_function_declarator is the FuncDeclarator node of a declarator, or
// NULL_NODE when its outermost type is not a function.
sema_function_declarator :: proc(s: ^Sema, declarator: NodeId) -> NodeId {
	direct := s.ast.nodes[declarator].data.(Declarator).direct
	found: NodeId = NULL_NODE
	for direct != NULL_NODE {
		#partial switch data in s.ast.nodes[direct].data {
		case FuncDeclarator:
			// The parameters of the function are those of the declarator nearest the
			// name, so "int (*pick(int i))(int)" takes one parameter and not the one
			// the outer declarator names for the result (6.7.5.3).
			found = direct
			direct = data.result
		case ParenDeclarator:
			direct = data.inner
		case Declarator:
			direct = data.direct
		case:
			return found
		}
	}
	return found
}

// sema_static_assert checks _Static_assert: the condition must be a nonzero
// integer constant.
sema_static_assert :: proc(s: ^Sema, assertion: StaticAssert) {
	value, ok := sema_constant(s, assertion.cond)
	if !ok {
		sema_error(s, assertion.cond, "the condition of _Static_assert is not a constant")
		return
	}
	if value == 0 {
		message := ""
		if assertion.message != NULL_NODE {
			message = s.ast.nodes[assertion.message].data.(StringLiteral).value
		}
		sema_error(s, assertion.cond, "static assertion failed: %s", message)
	}
}

// sema_redeclaration decides what a name that is already declared in the same
// scope means (6.7 and 6.9.2). A declaration that only repeats the type of an
// object is a tentative definition and is allowed; one with a different type, or
// a second definition of the same object, is an error.
sema_redeclaration :: proc(s: ^Sema, symbol: Symbol, has_initializer: bool) -> (existing: SymbolId, redeclared: bool) {
	// Only a declaration at file scope may repeat another one: in a block the name
	// is taken, and sema_define says so (6.2.1).
	if len(s.scopes) > 1 {
		return NO_SYMBOL, false
	}
	scope := &s.scopes[len(s.scopes) - 1]
	id, found := scope[symbol.name]
	if !found {
		return NO_SYMBOL, false
	}
	previous := s.symbols[id]
	if previous.kind != .Variable || symbol.kind != .Variable {
		return NO_SYMBOL, false
	}
	// Two declarations of one object may not disagree about its linkage (6.2.2).
	if (previous.storage == .Static) != (symbol.storage == .Static) {
		sema_error_at_decl(s, symbol.decl, "'%s' is declared both static and not static", sema_name(s, symbol.name))
		return NO_SYMBOL, true
	}
	// A declaration of unknown size and one that gives the size make one object of
	// the size the second one names (6.2.7).
	if sema_completes_array(s, previous.type, symbol.type) {
		s.symbols[id].type = symbol.type
		s.symbols[id].defined = s.symbols[id].defined || has_initializer
		return id, true
	}
	if !type_same_unqualified(&s.pool.types, previous.type, symbol.type) {
		sema_error_at_decl(s, symbol.decl, "'%s' is declared with two different types: %s and %s", sema_name(s, symbol.name), type_string(s, previous.type), type_string(s, symbol.type))
		return NO_SYMBOL, true
	}
	if has_initializer && previous.defined {
		sema_error_at_decl(s, symbol.decl, "'%s' is defined twice", sema_name(s, symbol.name))
		return NO_SYMBOL, true
	}
	s.symbols[id].defined = s.symbols[id].defined || has_initializer
	return id, true
}
