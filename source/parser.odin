package main

import "core:fmt"
import "core:strings"

// Recursive descent parser for C11 (ISO/IEC 9899:2011 6.5 to 6.9). It turns the
// token stream of the preprocessor into the tree of ast.odin.
//
// The parser looks at one token (Parser.tok) and can peek further with
// pp_peek. The only place where C is not context free is telling a typedef name
// from an ordinary identifier, so the parser keeps the typedef names of every
// open scope (Parser.scopes) and asks parser_is_typedef.
//
// Errors: a syntax error is reported and the parser then skips to the end of the
// statement or declaration it was reading, so one run reports every error in
// the file, not only the first. What it could not read is left out of the tree,
// and a file with errors is never handed to the later phases.

Parser :: struct {
	pp:     ^Preprocessor,
	ast:    ^Ast,
	pool:   ^Pool,
	diags:  ^Diagnostics,
	tok:    Token, // the token being looked at
	prev:   Token, // the token before it, the last one that was consumed
	// Set when the construct being read can not go on. The loops that read
	// statements and declarations then recover and keep going.
	failed: bool,
	// How many errors were reported, so a loop can tell whether the item it just
	// read went wrong.
	errors: int,
	// The typedef names of every open scope, innermost last. A map per scope
	// keeps the search short and lets a block hide an outer typedef.
	scopes: [dynamic]map[StringId]bool,
	// The standard the file is written in, which decides whether a C11 keyword
	// is a keyword here or a name.
	standard: Standard,
}

// parser_init prepares the parser to read the whole of pp's output into ast,
// which must be empty. It does not parse anything yet.
parser_init :: proc(p: ^Parser, pp: ^Preprocessor, ast: ^Ast, standard: Standard) {
	p.standard = standard
	p.pp = pp
	p.ast = ast
	p.pool = pp.pool
	p.diags = pp.diags
	p.scopes = make([dynamic]map[StringId]bool)
	parser_push_scope(p)
	// __builtin_va_list is a type name before any declaration has been read, so the
	// parser has to know it: a system header writes "typedef __builtin_va_list
	// va_list;", which is a typedef of a typedef name (6.7.8).
	parser_declare_typedef(p, pool_intern_string(p.pool, "__builtin_va_list"))
	p.tok = pp_next(pp)
	p.prev = p.tok
}

parser_destroy :: proc(p: ^Parser) {
	for scope in p.scopes {
		delete(scope)
	}
	delete(p.scopes)
	p^ = {}
}

// ---------------------------------------------------------------------------
// Tokens
// ---------------------------------------------------------------------------

parser_at :: proc(p: ^Parser, kind: TokenKind) -> bool {
	return p.tok.kind == kind
}

// parser_peek_kind is the kind of the token `ahead` places after the current
// one. ahead 0 is the token that comes next.
parser_peek_kind :: proc(p: ^Parser, ahead := 0) -> TokenKind {
	return pp_peek(p.pp, ahead).kind
}

parser_advance :: proc(p: ^Parser) {
	p.prev = p.tok
	if p.tok.kind != .Eof {
		p.tok = pp_next(p.pp)
	}
}

parser_accept :: proc(p: ^Parser, kind: TokenKind) -> bool {
	if !parser_at(p, kind) {
		return false
	}
	parser_advance(p)
	return true
}

// parser_expect consumes the token, or reports that it was needed and stops.
parser_expect :: proc(p: ^Parser, kind: TokenKind) -> bool {
	if p.failed {
		// The construct is already lost; leave the tokens for the recovery.
		return false
	}
	if parser_accept(p, kind) {
		return true
	}
	parser_error_at(p, p.tok, "expected %s, found %s", token_description(kind), token_description(p.tok.kind))
	return false
}

// token_description names a token for a diagnostic: its spelling when it has one,
// and the kind of token it is otherwise.
token_description :: proc(kind: TokenKind) -> string {
	if spelling := token_spelling(kind); spelling != "" {
		return fmt.tprintf("'%s'", spelling)
	}
	return fmt.tprintf("%v", kind)
}

// parser_error_at reports a syntax error at a token and stops the construct
// being read. The enclosing loop recovers and reads the next one.
parser_error_at :: proc(p: ^Parser, token: Token, format: string, args: ..any) {
	// A token that came out of a macro points at where the macro was used, which is
	// what the reader needs to see.
	if token.expanded {
		diag_report_expansion(p.diags, .Error, pp_location(token), token.use, format, ..args)
	} else {
		diag_error(p.diags, pp_location(token), format, ..args)
	}
	p.failed = true
	p.errors += 1
}

// parser_recover skips what is left of the statement or declaration that went
// wrong: everything up to the next ';' at the same depth, or the '}' that ends
// the block. It always moves at least one token, so a loop that recovers can
// not spin in place.
// With stop_at_brace the '}' that ends a block is left for the block to close,
// which is what the loop of a compound statement wants; without it a stray '}'
// is skipped, which is what the loop over the file wants.
parser_recover :: proc(p: ^Parser, stop_at_brace := false) {
	depth := 0
	for !parser_at(p, .Eof) {
		#partial switch p.tok.kind {
		case .LBrace:
			depth += 1
		case .RBrace:
			if depth == 0 {
				p.failed = false
				if !stop_at_brace {
					parser_advance(p)
				}
				return
			}
			depth -= 1
		case .Semicolon:
			if depth == 0 {
				parser_advance(p)
				p.failed = false
				return
			}
		}
		parser_advance(p)
	}
	p.failed = false
}

// parser_error is parser_error_at for the token being looked at.
parser_error :: proc(p: ^Parser, format: string, args: ..any) {
	parser_error_at(p, p.tok, format, ..args)
}

// parser_here is where the token being looked at starts, for node spans.
parser_here :: proc(p: ^Parser) -> Span {
	return pp_location(p.tok)
}

// parser_span returns the span from `first` up to the end of the last consumed
// token. A token that comes from a macro in another file ends the span early,
// at the first token, since a span names one file.
parser_span :: proc(p: ^Parser, first: Span) -> Span {
	last := pp_location(p.prev)
	if last.source != first.source || last.end < first.start {
		return first
	}
	return Span{source = first.source, start = first.start, end = last.end}
}

// parser_ident reads an identifier and returns its name.
parser_ident :: proc(p: ^Parser) -> (name: string, ok: bool) {
	if !parser_at(p, .Identifier) {
		parser_error(p, "expected an identifier, found %v", p.tok.kind)
		return "", false
	}
	name = pool_string(p.pool, p.tok.name)
	parser_advance(p)
	return name, true
}

// ---------------------------------------------------------------------------
// Scopes and typedef names
// ---------------------------------------------------------------------------

parser_push_scope :: proc(p: ^Parser) {
	append(&p.scopes, make(map[StringId]bool))
}

parser_pop_scope :: proc(p: ^Parser) {
	if len(p.scopes) == 0 {
		return
	}
	delete(p.scopes[len(p.scopes) - 1])
	pop(&p.scopes)
}

// parser_declare_typedef makes name a typedef name in the innermost scope.
parser_declare_typedef :: proc(p: ^Parser, name: StringId) {
	if len(p.scopes) == 0 {
		return
	}
	p.scopes[len(p.scopes) - 1][name] = true
}

parser_is_typedef :: proc(p: ^Parser, name: StringId) -> bool {
	for i := len(p.scopes) - 1; i >= 0; i -= 1 {
		if p.scopes[i][name] {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------
// Translation unit
// ---------------------------------------------------------------------------

// parser_parse reads every declaration of the file into ast. It returns whether
// the whole file was parsed.
parser_parse :: proc(p: ^Parser) -> bool {
	first := parser_here(p)
	decls := make([dynamic]NodeId, context.temp_allocator)
	for !parser_at(p, .Eof) {
		if parser_accept(p, .Semicolon) {
			continue
		}
		decl := parse_external_declaration(p)
		if p.failed {
			parser_recover(p)
		}
		if decl != NULL_NODE {
			append(&decls, decl)
		}
	}
	list := ast_add_list(p.ast, decls[:])
	p.ast.root = parser_node(p, parser_span(p, first), TranslationUnit{decls = list})
	return p.errors == 0
}

// parse_external_declaration reads one function definition or declaration.
parse_external_declaration :: proc(p: ^Parser) -> NodeId {
	if parser_at(p, .KwStaticAssert) {
		return parse_static_assert(p)
	}
	start := parser_here(p)
	specs := parse_decl_specs(p)
	if p.failed {
		return NULL_NODE
	}
	if parser_accept(p, .Semicolon) {
		span := parser_span(p, start)
		return parser_node(p, span, Declaration{specs = specs})
	}
	declarator := parse_declarator(p, false)
	if p.failed {
		return NULL_NODE
	}
	if declarator_is_function(p, declarator) && (parser_at(p, .LBrace) || parser_at_decl_start(p)) {
		return parse_function_def(p, specs, declarator, start)
	}
	return parse_declaration_rest(p, specs, declarator, start)
}

// parse_declaration reads a declaration where a statement can appear, and a
// _Static_assert, which looks like one.
parse_declaration :: proc(p: ^Parser) -> NodeId {
	if parser_at(p, .KwStaticAssert) {
		return parse_static_assert(p)
	}
	start := parser_here(p)
	specs := parse_decl_specs(p)
	if p.failed {
		return NULL_NODE
	}
	if parser_accept(p, .Semicolon) {
		span := parser_span(p, start)
		return parser_node(p, span, Declaration{specs = specs})
	}
	declarator := parse_declarator(p, false)
	if p.failed {
		return NULL_NODE
	}
	return parse_declaration_rest(p, specs, declarator, start)
}

// parse_declaration_rest reads the initializers and the other declarators of a
// declaration whose specifiers and first declarator are already read, then the
// ';'. It is also where the typedef names of the declaration are recorded.
parse_declaration_rest :: proc(
	p: ^Parser,
	specs: DeclSpecs,
	first_declarator: NodeId,
	start: Span,
) -> NodeId {
	items := make([dynamic]NodeId, context.temp_allocator)
	declarator := first_declarator
	for !p.failed {
		append(&items, parse_init_declarator(p, declarator))
		if !parser_accept(p, .Comma) {
			break
		}
		declarator = parse_declarator(p, false)
	}
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	if specs.storage == .Typedef {
		for item in items {
			record_typedef_name(p, item)
		}
	}
	span := parser_span(p, start)
	list := ast_add_list(p.ast, items[:])
	return parser_node(p, span, Declaration{specs = specs, items = list})
}

// record_typedef_name adds the name a typedef declares to the scope.
@(private = "file")
record_typedef_name :: proc(p: ^Parser, item: NodeId) {
	init_declarator := &p.ast.nodes[item].data.(InitDeclarator)
	if name, ok := declarator_name(p.ast, p.pool, init_declarator.declarator); ok {
		parser_declare_typedef(p, name)
	} else {
	}
}

// declarator_name returns the name a declarator declares, if it declares one.
declarator_name :: proc(ast: ^Ast, pool: ^Pool, declarator: NodeId) -> (name: StringId, ok: bool) {
	if declarator == NULL_NODE {
		return NULL_STRING, false
	}
	direct := ast.nodes[declarator].data.(Declarator).direct
	for direct != NULL_NODE {
		#partial switch data in ast.nodes[direct].data {
		case IdentDeclarator:
			return pool_intern_string(pool, data.name), true
		case ParenDeclarator:
			return declarator_name(ast, pool, data.inner)
		case ArrayDeclarator:
			direct = data.element
		case FuncDeclarator:
			direct = data.result
		case:
			return NULL_STRING, false
		}
	}
	return NULL_STRING, false
}

// declarator_is_function reports whether the outermost type of a declarator is
// a function, which makes a declaration with a body a definition.
declarator_is_function :: proc(p: ^Parser, declarator: NodeId) -> bool {
	direct := p.ast.nodes[declarator].data.(Declarator).direct
	for direct != NULL_NODE {
		#partial switch data in p.ast.nodes[direct].data {
		case FuncDeclarator:
			return true
		case ParenDeclarator:
			return declarator_is_function(p, data.inner)
		case:
			return false
		}
	}
	return false
}

// parse_function_def reads a function definition: the parameter scope, the
// declarations of a K&R definition, and the body.
parse_function_def :: proc(p: ^Parser, specs: DeclSpecs, declarator: NodeId, start: Span) -> NodeId {
	parser_push_scope(p)
	old_decls := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed && parser_at_decl_start(p) && !parser_at(p, .LBrace) {
		append(&old_decls, parse_declaration(p))
	}
	body := parse_compound_stmt(p)
	parser_pop_scope(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, FunctionDef{
		specs = specs,
		declarator = declarator,
		old_decls = ast_add_list(p.ast, old_decls[:]),
		body = body,
	})
}

parse_static_assert :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	if !parser_requires_c11(p, "_Static_assert") {
		return NULL_NODE
	}
	parser_advance(p) // _Static_assert
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	cond := parse_conditional(p)
	if !parser_expect(p, .Comma) {
		return NULL_NODE
	}
	message := parse_primary(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, StaticAssert{cond = cond, message = message})
}

// ---------------------------------------------------------------------------
// Declaration specifiers
// ---------------------------------------------------------------------------

// parser_at_decl_start reports whether a declaration can start here, which is
// how a block tells a declaration from a statement.
parser_at_decl_start :: proc(p: ^Parser) -> bool {
	return token_starts_decl(p, p.tok)
}

// token_starts_decl is parser_at_decl_start for a token that is not the
// current one, such as a peeked one.
token_starts_decl :: proc(p: ^Parser, token: Token) -> bool {
	#partial switch token.kind {
	case .KwTypedef, .KwExtern, .KwStatic, .KwAuto, .KwRegister, .KwThreadLocal,
	     .KwInline, .KwNoreturn, .KwConst, .KwRestrict, .KwVolatile, .KwAtomic,
	     .KwVoid, .KwChar, .KwShort, .KwInt, .KwLong, .KwFloat, .KwDouble,
	     .KwSigned, .KwUnsigned, .KwBool, .KwComplex, .KwImaginary,
	     .KwStruct, .KwUnion, .KwEnum, .KwAlignas:
		return true
	case .Identifier:
		return parser_is_typedef(p, token.name)
	case:
		return false
	}
}

// token_starts_type reports whether a token can begin a type name, which is how
// a '(' tells a cast or sizeof from a parenthesized expression.
token_starts_type :: proc(p: ^Parser, token: Token) -> bool {
	#partial switch token.kind {
	case .KwConst, .KwRestrict, .KwVolatile, .KwAtomic,
	     .KwVoid, .KwChar, .KwShort, .KwInt, .KwLong, .KwFloat, .KwDouble,
	     .KwSigned, .KwUnsigned, .KwBool, .KwComplex, .KwImaginary,
	     .KwStruct, .KwUnion, .KwEnum, .KwAlignas:
		return true
	case .Identifier:
		return parser_is_typedef(p, token.name)
	case:
		return false
	}
}

// parser_at_decl_spec reports whether the token being looked at is part of the
// specifier-qualifier-list of a declaration. A typedef name continues the list
// only while no type was given yet, which is what makes "T x" a declaration of
// x and "T T" a declaration of a variable T that hides the typedef.
parser_at_decl_spec :: proc(p: ^Parser, specs: ^DeclSpecs) -> bool {
	#partial switch p.tok.kind {
	case .KwTypedef, .KwExtern, .KwStatic, .KwAuto, .KwRegister, .KwThreadLocal,
	     .KwInline, .KwNoreturn, .KwConst, .KwRestrict, .KwVolatile, .KwAtomic,
	     .KwVoid, .KwChar, .KwShort, .KwInt, .KwLong, .KwFloat, .KwDouble,
	     .KwSigned, .KwUnsigned, .KwBool, .KwComplex, .KwImaginary,
	     .KwStruct, .KwUnion, .KwEnum, .KwAlignas:
		return true
	case .Identifier:
		return specs.type == NULL_NODE && parser_is_typedef(p, p.tok.name)
	}
	return false
}

// parse_decl_specs reads the specifier-qualifier-list of a declaration.
parse_decl_specs :: proc(p: ^Parser) -> DeclSpecs {
	specs := DeclSpecs{type = NULL_NODE}
	builtins := make([dynamic]NodeId, context.temp_allocator)
	alignments := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed && parser_at_decl_spec(p, &specs) {
		// A typedef name is a type specifier only when no type specifier has been
		// read yet: in "int point", the name declares an object even when "point" is
		// a typedef in an outer scope (6.7.7p2).
		if p.tok.kind == .Identifier && (specs.type != NULL_NODE || len(builtins) > 0) {
			break
		}
		parse_one_spec(p, &specs, &builtins, &alignments)
	}
	specs.builtins = ast_add_list(p.ast, builtins[:])
	specs.alignments = ast_add_list(p.ast, alignments[:])
	return specs
}

// parser_requires_c11 reports whether a construct needs C11, and says so when the
// file is being read as C99. The keywords it covers are the ones C11 added.
parser_requires_c11 :: proc(p: ^Parser, what: string) -> bool {
	if p.standard == .C11 {
		return true
	}
	parser_error(p, "%s is a C11 feature, and --std=c99 does not have it", what)
	return false
}

// parser_c11_keyword is parser_requires_c11 for a specifier keyword, and false
// for a token that is not one of the keywords C11 added.
parser_c11_keyword :: proc(p: ^Parser, token: Token) -> (allowed: bool, checked: bool) {
	#partial switch token.kind {
	case .KwAtomic:
		return parser_requires_c11(p, "_Atomic"), true
	case .KwAlignas:
		return parser_requires_c11(p, "_Alignas"), true
	case .KwNoreturn:
		return parser_requires_c11(p, "_Noreturn"), true
	case .KwThreadLocal:
		return parser_requires_c11(p, "_Thread_local"), true
	}
	return true, false
}

// parse_one_spec reads the one specifier the parser is looking at.
parse_one_spec :: proc(p: ^Parser, specs: ^DeclSpecs, builtins: ^[dynamic]NodeId, alignments: ^[dynamic]NodeId) {
	if allowed, checked := parser_c11_keyword(p, p.tok); checked && !allowed {
		return
	}
	#partial switch p.tok.kind {
	case .KwTypedef, .KwExtern, .KwStatic, .KwAuto, .KwRegister, .KwThreadLocal:
		// _Thread_local says where the object lives and not how it is linked, so it
		// is recorded on its own and leaves the storage class alone (6.7.1p4).
		if p.tok.kind == .KwThreadLocal {
			specs.thread_local = true
			if specs.storage == .None {
				specs.storage = .ThreadLocal
			}
		} else {
			specs.storage = storage_class(p.tok.kind)
		}
		parser_advance(p)
	case .KwInline, .KwNoreturn:
		specs.functions += function_specifier(p.tok.kind)
		parser_advance(p)
	case .KwConst, .KwRestrict, .KwVolatile:
		specs.qualifiers += type_qualifier(p.tok.kind)
		parser_advance(p)
	case .KwAtomic:
		parse_atomic_spec(p, specs)
	case .KwVoid, .KwChar, .KwShort, .KwInt, .KwLong, .KwFloat, .KwDouble,
	     .KwSigned, .KwUnsigned, .KwBool, .KwComplex, .KwImaginary:
		append(builtins, parse_builtin_spec(p))
	case .KwStruct, .KwUnion:
		specs.type = parse_struct_type(p)
	case .KwEnum:
		specs.type = parse_enum_type(p)
	case .KwAlignas:
		append(alignments, parse_alignas(p))
	case .Identifier:
		span := pp_location(p.tok)
		specs.type = parser_node(p, span, TypedefName{name = pool_string(p.pool, p.tok.name)})
		parser_advance(p)
	}
}

// parse_atomic_spec reads _Atomic, which is a type specifier with a '(' after
// it and a qualifier without one.
parse_atomic_spec :: proc(p: ^Parser, specs: ^DeclSpecs) {
	if parser_peek_kind(p) == .LParen {
		specs.type = parse_atomic_type(p)
		return
	}
	specs.qualifiers += {.Atomic}
	parser_advance(p)
}

storage_class :: proc(kind: TokenKind) -> StorageClass {
	#partial switch kind {
	case .KwTypedef:
		return .Typedef
	case .KwExtern:
		return .Extern
	case .KwStatic:
		return .Static
	case .KwAuto:
		return .Auto
	case .KwRegister:
		return .Register
	case .KwThreadLocal:
		return .ThreadLocal
	}
	return .None
}

function_specifier :: proc(kind: TokenKind) -> FunctionSpecifiers {
	#partial switch kind {
	case .KwInline:
		return {.Inline}
	case .KwNoreturn:
		return {.Noreturn}
	}
	return {}
}

type_qualifier :: proc(kind: TokenKind) -> TypeQualifiers {
	#partial switch kind {
	case .KwConst:
		return {.Const}
	case .KwRestrict:
		return {.Restrict}
	case .KwVolatile:
		return {.Volatile}
	}
	return {}
}

parse_builtin_spec :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	kind: BuiltinType
	#partial switch p.tok.kind {
	case .KwVoid:
		kind = .Void
	case .KwChar:
		kind = .Char
	case .KwShort:
		kind = .Short
	case .KwInt:
		kind = .Int
	case .KwLong:
		kind = .Long
	case .KwFloat:
		kind = .Float
	case .KwDouble:
		kind = .Double
	case .KwSigned:
		kind = .Signed
	case .KwUnsigned:
		kind = .Unsigned
	case .KwBool:
		kind = .Bool
	case .KwComplex:
		kind = .Complex
	case .KwImaginary:
		kind = .Complex
	case:
		kind = .Int
	}
	parser_advance(p)
	return parser_node(p, span, BuiltinSpec{type = kind})
}

// parse_atomic_type reads _Atomic ( type-name ).
parse_atomic_type :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // _Atomic
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	type_name := parse_type_name(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, AtomicType{type = type_name})
}

// parse_alignas reads _Alignas ( type-name ) or _Alignas ( constant-expression ).
parse_alignas :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // _Alignas
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	inner := NULL_NODE
	if token_starts_type(p, p.tok) {
		inner = parse_type_name(p)
	} else {
		inner = parse_conditional(p)
	}
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	return inner
}

// ---------------------------------------------------------------------------
// Struct, union and enum specifiers
// ---------------------------------------------------------------------------

// parse_struct_type reads struct-or-union specifier (6.7.2.1).
parse_struct_type :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	record := StructType{kind = .Struct}
	if parser_at(p, .KwUnion) {
		record.kind = .Union
	}
	parser_advance(p)
	if parser_at(p, .Identifier) {
		record.name = pool_string(p.pool, p.tok.name)
		parser_advance(p)
	}
	if parser_accept(p, .LBrace) {
		record.has_body = true
		members := make([dynamic]NodeId, context.temp_allocator)
		for !p.failed && !parser_at(p, .RBrace) {
			if parser_at(p, .KwStaticAssert) {
				append(&members, parse_static_assert(p))
			} else {
				append(&members, parse_field_decl(p))
			}
		}
		if !parser_expect(p, .RBrace) {
			return NULL_NODE
		}
		record.members = ast_add_list(p.ast, members[:])
	}
	if record.name == "" && !record.has_body {
		parser_error(p, "expected a tag or a body after %v", p.prev.kind)
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, record)
}

// parse_field_decl reads one struct-declaration (6.7.2.1): the specifiers and
// the declarators, each with an optional bit-field width.
parse_field_decl :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	specs := parse_decl_specs(p)
	if p.failed {
		return NULL_NODE
	}
	fields := make([dynamic]NodeId, context.temp_allocator)
	if parser_accept(p, .Semicolon) {
		span := parser_span(p, start)
		return parser_node(p, span, FieldDecl{specs = specs})
	}
	for !p.failed {
		append(&fields, parse_field(p))
		if !parser_accept(p, .Comma) {
			break
		}
	}
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, FieldDecl{
		specs = specs,
		fields = ast_add_list(p.ast, fields[:]),
	})
}

// parse_field reads one member: an optional declarator, then an optional
// bit-field width after a ':'.
parse_field :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	field := Field{declarator = NULL_NODE, bit_width = NULL_NODE}
	if !parser_at(p, .Colon) {
		field.declarator = parse_declarator(p, false)
		if p.failed {
			return NULL_NODE
		}
	}
	if parser_accept(p, .Colon) {
		field.bit_width = parse_conditional(p)
	}
	span := parser_span(p, start)
	return parser_node(p, span, field)
}

// parse_enum_type reads enum specifier (6.7.2.2).
parse_enum_type :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // enum
	enum_type := EnumType{}
	if parser_at(p, .Identifier) {
		enum_type.name = pool_string(p.pool, p.tok.name)
		parser_advance(p)
	}
	if parser_accept(p, .LBrace) {
		enum_type.has_body = true
		enumerators := make([dynamic]NodeId, context.temp_allocator)
		for !p.failed && !parser_at(p, .RBrace) {
			append(&enumerators, parse_enumerator(p))
			if !parser_accept(p, .Comma) {
				break
			}
		}
		if !parser_expect(p, .RBrace) {
			return NULL_NODE
		}
		enum_type.enumerators = ast_add_list(p.ast, enumerators[:])
	}
	if enum_type.name == "" && !enum_type.has_body {
		parser_error(p, "expected a tag or a body after 'enum'")
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, enum_type)
}

parse_enumerator :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	name, ok := parser_ident(p)
	if !ok {
		return NULL_NODE
	}
	enumerator := Enumerator{name = name, value = NULL_NODE}
	if parser_accept(p, .Assign) {
		enumerator.value = parse_conditional(p)
	}
	span := parser_span(p, start)
	return parser_node(p, span, enumerator)
}

// ---------------------------------------------------------------------------
// Declarators (6.7.6)
// ---------------------------------------------------------------------------

// parse_type_name reads a type-name: specifiers and an abstract declarator.
parse_type_name :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	specs := parse_decl_specs(p)
	if p.failed {
		return NULL_NODE
	}
	declarator := parse_declarator(p, true)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, TypeName{specs = specs, declarator = declarator})
}

// parse_declarator reads pointer? direct-declarator. An abstract declarator
// (inside a type-name) has no name.
parse_declarator :: proc(p: ^Parser, abstract: bool) -> NodeId {
	start := parser_here(p)
	pointer := parse_pointer(p)
	direct := parse_direct_declarator(p, abstract)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, Declarator{pointer = pointer, direct = direct})
}

// parse_pointer reads the '*'s in front of a declarator, each with its
// qualifiers.
parse_pointer :: proc(p: ^Parser) -> List {
	levels := make([dynamic]NodeId, context.temp_allocator)
	for parser_at(p, .Star) {
		start := parser_here(p)
		parser_advance(p)
		qualifiers := parse_qualifiers(p)
		span := parser_span(p, start)
		append(&levels, parser_node(p, span, PointerLevel{qualifiers = qualifiers}))
	}
	return ast_add_list(p.ast, levels[:])
}

// parse_qualifiers reads any number of type qualifiers.
parse_qualifiers :: proc(p: ^Parser) -> TypeQualifiers {
	qualifiers: TypeQualifiers
	for {
		#partial switch p.tok.kind {
		case .KwConst:
			qualifiers += {.Const}
		case .KwRestrict:
			qualifiers += {.Restrict}
		case .KwVolatile:
			qualifiers += {.Volatile}
		case .KwAtomic:
			if parser_peek_kind(p) == .LParen {
				return qualifiers
			}
			qualifiers += {.Atomic}
		case:
			return qualifiers
		}
		parser_advance(p)
	}
}

// parse_direct_declarator reads the name or the parenthesized declarator that
// the suffixes hang from.
parse_direct_declarator :: proc(p: ^Parser, abstract: bool) -> NodeId {
	start := parser_here(p)
	direct := NULL_NODE
	if parser_at(p, .Identifier) && !abstract {
		direct = parse_ident_declarator(p)
	} else if parser_at(p, .LParen) && paren_starts_declarator(p, abstract) {
		parser_advance(p)
		inner := parse_declarator(p, abstract)
		if !parser_expect(p, .RParen) {
			return NULL_NODE
		}
		span := parser_span(p, start)
		direct = parser_node(p, span, ParenDeclarator{inner = inner})
	}
	return parse_declarator_suffix(p, direct)
}

parse_ident_declarator :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	name := pool_string(p.pool, p.tok.name)
	parser_advance(p)
	return parser_node(p, span, IdentDeclarator{name = name})
}

// paren_starts_declarator reports whether a '(' opens a parenthesized
// declarator rather than a parameter list. The token after it decides: a '*',
// another '(' or '[' starts a declarator, and so does a name that is not a
// typedef name and is not the start of an old style parameter list.
paren_starts_declarator :: proc(p: ^Parser, abstract: bool) -> bool {
	next := pp_peek(p.pp)
	#partial switch next.kind {
	case .Star, .LParen, .LBracket:
		return true
	case .Identifier:
		if abstract || parser_is_typedef(p, next.name) {
			return false
		}
		after := parser_peek_kind(p, 1)
		if after == .RParen {
			// "(name)" is a parenthesized declarator when a parameter list or an array
			// comes after it, as in "int (f)(void)": a parameter list is never
			// followed by another one (6.7.6.3).
			after_paren := parser_peek_kind(p, 2)
			return after_paren == .LParen || after_paren == .LBracket
		}
		return after != .Comma
	case:
		return false
	}
}

// parse_declarator_suffix reads the array and function suffixes of a
// declarator, left to right.
parse_declarator_suffix :: proc(p: ^Parser, base: NodeId) -> NodeId {
	direct := base
	for !p.failed {
		#partial switch p.tok.kind {
		case .LBracket:
			direct = parse_array_suffix(p, direct)
		case .LParen:
			direct = parse_function_suffix(p, direct)
		case:
			return direct
		}
	}
	return direct
}

// parse_array_suffix reads [ type-qualifier-list? static? assignment-expression? ]
// and the [*] of a variable length array.
parse_array_suffix :: proc(p: ^Parser, element: NodeId) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // '['
	array := ArrayDeclarator{element = element, size = NULL_NODE}
	if parser_accept(p, .KwStatic) {
		array.is_static = true
	}
	array.qualifiers = parse_qualifiers(p)
	if parser_accept(p, .Star) {
		array.is_star = true
	} else if !parser_at(p, .RBracket) {
		array.size = parse_assignment(p)
	}
	if !parser_expect(p, .RBracket) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, array)
}

// parse_function_suffix reads a parameter list, which may be empty, the single
// 'void', a prototype or an old style list of names.
parse_function_suffix :: proc(p: ^Parser, result: NodeId) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // '('
	function := FuncDeclarator{result = result}
	params := make([dynamic]NodeId, context.temp_allocator)
	names := make([dynamic]NodeId, context.temp_allocator)
	if !parser_at(p, .RParen) {
		parser_push_scope(p)
		parse_parameter_list(p, &function, &params, &names)
		parser_pop_scope(p)
	}
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	function.params = ast_add_list(p.ast, params[:])
	function.old_names = ast_add_list(p.ast, names[:])
	span := parser_span(p, start)
	return parser_node(p, span, function)
}

parse_parameter_list :: proc(
	p: ^Parser,
	function: ^FuncDeclarator,
	params: ^[dynamic]NodeId,
	names: ^[dynamic]NodeId,
) {
	for !p.failed {
		if parser_accept(p, .Ellipsis) {
			function.is_variadic = true
			return
		}
		if parser_at(p, .Identifier) && !parser_is_typedef(p, p.tok.name) {
			span := parser_here(p)
			name := pool_string(p.pool, p.tok.name)
			parser_advance(p)
			append(names, parser_node(p, span, Name{name = name}))
		} else {
			append(params, parse_param_decl(p))
		}
		if !parser_accept(p, .Comma) {
			return
		}
	}
}

parse_param_decl :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	specs := parse_decl_specs(p)
	if p.failed {
		return NULL_NODE
	}
	declarator := parse_declarator(p, false)
	span := parser_span(p, start)
	return parser_node(p, span, ParamDecl{specs = specs, declarator = declarator})
}

// ---------------------------------------------------------------------------
// Initializers (6.7.8)
// ---------------------------------------------------------------------------

// parse_initializer reads either an assignment-expression or a braced list.
parse_initializer :: proc(p: ^Parser) -> NodeId {
	if parser_at(p, .LBrace) {
		return parse_init_list(p)
	}
	return parse_assignment(p)
}

parse_init_list :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // '{'
	items := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed && !parser_at(p, .RBrace) {
		append(&items, parse_init_item(p))
		if !parser_accept(p, .Comma) {
			break
		}
	}
	if !parser_expect(p, .RBrace) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, InitList{items = ast_add_list(p.ast, items[:])})
}

// parse_init_item reads designators? initializer, as in {.x = 1} or {[2] = 3}.
parse_init_item :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	designators := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed {
		if parser_accept(p, .LBracket) {
			index := parse_conditional(p)
			span := parser_span(p, start)
			append(&designators, parser_node(p, span, IndexDesignator{index = index}))
			if !parser_expect(p, .RBracket) {
				return NULL_NODE
			}
		} else if parser_accept(p, .Dot) {
			span := parser_here(p)
			name, ok := parser_ident(p)
			if !ok {
				return NULL_NODE
			}
			append(&designators, parser_node(p, span, FieldDesignator{name = name}))
		} else {
			break
		}
	}
	if len(designators) > 0 && !parser_expect(p, .Assign) {
		return NULL_NODE
	}
	value := parse_initializer(p)
	span := parser_span(p, start)
	return parser_node(p, span, InitItem{
		designators = ast_add_list(p.ast, designators[:]),
		value = value,
	})
}

// ---------------------------------------------------------------------------
// Statements (6.8)
// ---------------------------------------------------------------------------

parse_statement :: proc(p: ^Parser) -> NodeId {
	#partial switch p.tok.kind {
	case .LBrace:
		return parse_compound_stmt(p)
	case .KwIf:
		return parse_if(p)
	case .KwSwitch:
		return parse_switch(p)
	case .KwWhile:
		return parse_while(p)
	case .KwDo:
		return parse_do_while(p)
	case .KwFor:
		return parse_for(p)
	case .KwGoto:
		return parse_goto(p)
	case .KwContinue:
		return parse_continue(p)
	case .KwBreak:
		return parse_break(p)
	case .KwReturn:
		return parse_return(p)
	case .KwCase:
		return parse_case(p)
	case .KwDefault:
		return parse_default(p)
	case .Identifier:
		if parser_peek_kind(p) == .Colon {
			return parse_labeled(p)
		}
		return parse_expr_statement(p)
	case:
		return parse_expr_statement(p)
	}
}

parse_compound_stmt :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	if !parser_expect(p, .LBrace) {
		return NULL_NODE
	}
	parser_push_scope(p)
	items := make([dynamic]NodeId, context.temp_allocator)
	for !parser_at(p, .RBrace) {
		if parser_at(p, .Eof) {
			parser_error(p, "unexpected end of file, expected '}'")
			break
		}
		item: NodeId
		if parser_at_decl_start(p) || parser_at(p, .KwStaticAssert) {
			item = parse_declaration(p)
		} else {
			item = parse_statement(p)
		}
		if p.failed {
			parser_recover(p, stop_at_brace = true)
		}
		if item != NULL_NODE {
			append(&items, item)
		}
	}
	parser_pop_scope(p)
	if !parser_expect(p, .RBrace) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, CompoundStmt{items = ast_add_list(p.ast, items[:])})
}

parse_if :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // if
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	cond := parse_expression(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	then_body := parse_statement(p)
	else_body := NULL_NODE
	if parser_accept(p, .KwElse) {
		else_body = parse_statement(p)
	}
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, IfStmt{cond = cond, then_body = then_body, else_body = else_body})
}

parse_switch :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // switch
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	cond := parse_expression(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	body := parse_statement(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, SwitchStmt{cond = cond, body = body})
}

parse_while :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // while
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	cond := parse_expression(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	body := parse_statement(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, WhileStmt{cond = cond, body = body})
}

parse_do_while :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // do
	body := parse_statement(p)
	if !parser_expect(p, .KwWhile) {
		return NULL_NODE
	}
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	cond := parse_expression(p)
	if !parser_expect(p, .RParen) || !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, DoWhileStmt{body = body, cond = cond})
}

// parse_for reads for ( init? ; cond? ; step? ) body. The init is a declaration
// or an expression.
parse_for :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // for
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	parser_push_scope(p)
	header, ok := parse_for_header(p)
	if !ok {
		return NULL_NODE
	}
	body := parse_statement(p)
	parser_pop_scope(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, ForStmt{init = header.init, cond = header.cond, step = header.step, body = body})
}

// ForHeader is what a for statement has between its parentheses.
@(private = "file")
ForHeader :: struct {
	init: NodeId,
	cond: NodeId,
	step: NodeId,
}

// parse_for_header reads "init? ; cond? ; step? )".
@(private = "file")
parse_for_header :: proc(p: ^Parser) -> (header: ForHeader, ok: bool) {
	header.init, ok = parse_for_init(p)
	if !ok {
		return {}, false
	}
	header.cond, ok = parse_for_cond(p)
	if !ok {
		return {}, false
	}
	header.step, ok = parse_for_step(p)
	return header, ok
}

// parse_for_init reads the first clause of a for statement, with its ';'. A
// declaration brings its own ';', an expression does not. The expression is
// wrapped in a statement so it goes through the same paths as any other
// expression statement: sema and code generation both dispatch on statements.
@(private = "file")
parse_for_init :: proc(p: ^Parser) -> (init: NodeId, ok: bool) {
	init = NULL_NODE
	if parser_at_decl_start(p) {
		return parse_declaration(p), true
	}
	if !parser_at(p, .Semicolon) {
		start := parser_here(p)
		expr := parse_expression(p)
		init = parser_node(p, parser_span(p, start), ExprStmt{expr = expr})
	}
	return init, parser_expect(p, .Semicolon)
}

// parse_for_cond reads the condition of a for statement, with its ';'.
@(private = "file")
parse_for_cond :: proc(p: ^Parser) -> (cond: NodeId, ok: bool) {
	cond = NULL_NODE
	if !parser_at(p, .Semicolon) {
		cond = parse_expression(p)
	}
	return cond, parser_expect(p, .Semicolon)
}

// parse_for_step reads the step of a for statement, with the ')' that closes it.
@(private = "file")
parse_for_step :: proc(p: ^Parser) -> (step: NodeId, ok: bool) {
	step = NULL_NODE
	if !parser_at(p, .RParen) {
		step = parse_expression(p)
	}
	return step, parser_expect(p, .RParen)
}

parse_goto :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // goto
	name, ok := parser_ident(p)
	if !ok || !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, GotoStmt{label = name})
}

parse_continue :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // continue
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	return ast_add_continue_stmt(p.ast, parser_span(p, start))
}

parse_break :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // break
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	return ast_add_break_stmt(p.ast, parser_span(p, start))
}

parse_return :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // return
	value := NULL_NODE
	if !parser_at(p, .Semicolon) {
		value = parse_expression(p)
	}
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, ReturnStmt{value = value})
}

parse_case :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // case
	value := parse_conditional(p)
	if !parser_expect(p, .Colon) {
		return NULL_NODE
	}
	body := parse_statement(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, CaseStmt{value = value, body = body})
}

parse_default :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // default
	if !parser_expect(p, .Colon) {
		return NULL_NODE
	}
	body := parse_statement(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, DefaultStmt{body = body})
}

parse_labeled :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	name, ok := parser_ident(p)
	if !ok || !parser_expect(p, .Colon) {
		return NULL_NODE
	}
	body := parse_statement(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, LabeledStmt{label = name, body = body})
}

// parse_expr_statement reads an expression statement, or the empty statement
// of a lone ';'.
parse_expr_statement :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	expr := NULL_NODE
	if !parser_at(p, .Semicolon) {
		expr = parse_expression(p)
	}
	if !parser_expect(p, .Semicolon) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, ExprStmt{expr = expr})
}

// parser_node adds a node with a payload literal. It is ast_add with the pool
// of the parser, so the parse procs stay short.
parser_node :: proc(p: ^Parser, span: Span, data: NodeData) -> NodeId {
	return ast_add(p.ast, span, data)
}

// ---------------------------------------------------------------------------
// Expressions (6.5)
// ---------------------------------------------------------------------------

// parse_expression reads an expression, which is one or more assignments
// separated by commas.
parse_expression :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	first := parse_assignment(p)
	if p.failed || !parser_at(p, .Comma) {
		return first
	}
	exprs := make([dynamic]NodeId, context.temp_allocator)
	append(&exprs, first)
	for parser_accept(p, .Comma) {
		append(&exprs, parse_assignment(p))
	}
	span := parser_span(p, start)
	return parser_node(p, span, CommaExpr{exprs = ast_add_list(p.ast, exprs[:])})
}

// parse_assignment reads an assignment-expression. The right side is another
// assignment, which makes the operator right associative.
parse_assignment :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	target := parse_conditional(p)
	if p.failed {
		return NULL_NODE
	}
	op, ok := assign_op(p.tok.kind)
	if !ok {
		return target
	}
	parser_advance(p)
	value := parse_assignment(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, AssignExpr{op = op, target = target, value = value})
}

assign_op :: proc(kind: TokenKind) -> (op: AssignOp, ok: bool) {
	#partial switch kind {
	case .Assign:
		return .Assign, true
	case .StarAssign:
		return .MulAssign, true
	case .SlashAssign:
		return .DivAssign, true
	case .PercentAssign:
		return .ModAssign, true
	case .PlusAssign:
		return .AddAssign, true
	case .MinusAssign:
		return .SubAssign, true
	case .ShlAssign:
		return .ShiftLeftAssign, true
	case .ShrAssign:
		return .ShiftRightAssign, true
	case .AmpAssign:
		return .BitAndAssign, true
	case .CaretAssign:
		return .BitXorAssign, true
	case .PipeAssign:
		return .BitOrAssign, true
	case:
		return .Assign, false
	}
}

// parse_conditional reads a conditional-expression: cond ? then : else.
parse_conditional :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	cond := parse_binary(p, 1)
	if p.failed || !parser_accept(p, .Question) {
		return cond
	}
	then_expr := parse_expression(p)
	if !parser_expect(p, .Colon) {
		return NULL_NODE
	}
	else_expr := parse_conditional(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, CondExpr{cond = cond, then_expr = then_expr, else_expr = else_expr})
}

// parse_binary reads the binary operators with a precedence of at least
// min_precedence (6.5.5 to 6.5.14). Higher numbers bind tighter.
parse_binary :: proc(p: ^Parser, min_precedence: int) -> NodeId {
	left := parse_cast(p)
	for !p.failed {
		op, precedence, ok := binary_op(p.tok.kind)
		if !ok || precedence < min_precedence {
			break
		}
		parser_advance(p)
		right := parse_binary(p, precedence + 1)
		if p.failed {
			return NULL_NODE
		}
		span := span_cover(ast_span(p.ast, left), ast_span(p.ast, right))
		left = parser_node(p, span, BinaryExpr{op = op, left = left, right = right})
	}
	return left
}

binary_op :: proc(kind: TokenKind) -> (op: BinaryOp, precedence: int, ok: bool) {
	#partial switch kind {
	case .PipePipe:
		return .LogicalOr, 1, true
	case .AmpAmp:
		return .LogicalAnd, 2, true
	case .Pipe:
		return .BitOr, 3, true
	case .Caret:
		return .BitXor, 4, true
	case .Amp:
		return .BitAnd, 5, true
	case .EqEq:
		return .Equal, 6, true
	case .NotEq:
		return .NotEqual, 6, true
	case .Lt:
		return .Less, 7, true
	case .Gt:
		return .Greater, 7, true
	case .Le:
		return .LessEqual, 7, true
	case .Ge:
		return .GreaterEqual, 7, true
	case .Shl:
		return .ShiftLeft, 8, true
	case .Shr:
		return .ShiftRight, 8, true
	case .Plus:
		return .Add, 9, true
	case .Minus:
		return .Sub, 9, true
	case .Star:
		return .Mul, 10, true
	case .Slash:
		return .Div, 10, true
	case .Percent:
		return .Mod, 10, true
	case:
		return .Add, 0, false
	}
}

// parse_cast reads a cast expression, or a compound literal, or a unary
// expression when there is no '(' with a type name.
parse_cast :: proc(p: ^Parser) -> NodeId {
	if !parser_at(p, .LParen) || !token_starts_type(p, pp_peek(p.pp)) {
		return parse_unary(p)
	}
	start := parser_here(p)
	parser_advance(p)
	type_name := parse_type_name(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	if parser_at(p, .LBrace) {
		init := parse_init_list(p)
		span := parser_span(p, start)
		// A compound literal is a postfix expression, so its suffixes follow it
		// (6.5.2): (int []){1, 2}[1] is the second element.
		return parse_postfix_suffixes(p, parser_node(p, span, CompoundLiteral{type = type_name, init = init}))
	}
	operand := parse_cast(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, CastExpr{type = type_name, operand = operand})
}

// parse_unary reads a unary expression: the prefix operators, sizeof,
// _Alignof, or a postfix expression.
parse_unary :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	op: UnaryOp
	ok: bool
	#partial switch p.tok.kind {
	case .Amp:
		op, ok = .AddressOf, true
	case .Star:
		op, ok = .Deref, true
	case .Plus:
		op, ok = .Plus, true
	case .Minus:
		op, ok = .Minus, true
	case .Tilde:
		op, ok = .BitNot, true
	case .Bang:
		op, ok = .LogicalNot, true
	case .PlusPlus:
		op, ok = .PreIncrement, true
	case .MinusMinus:
		op, ok = .PreDecrement, true
	case .KwSizeof:
		return parse_sizeof(p)
	case .KwAlignof:
		return parse_alignof(p)
	case:
		return parse_postfix(p)
	}
	parser_advance(p)
	operand := parse_cast(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, UnaryExpr{op = op, operand = operand})
}

// parse_sizeof reads sizeof unary-expression or sizeof ( type-name ).
parse_sizeof :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // sizeof
	if parser_at(p, .LParen) && token_starts_type(p, pp_peek(p.pp)) {
		parser_advance(p)
		type_name := parse_type_name(p)
		if !parser_expect(p, .RParen) {
			return NULL_NODE
		}
		span := parser_span(p, start)
		return parser_node(p, span, SizeofTypeExpr{type = type_name})
	}
	operand := parse_unary(p)
	if p.failed {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, SizeofExpr{operand = operand})
}

parse_alignof :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // _Alignof
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	type_name := parse_type_name(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, AlignofExpr{type = type_name})
}

// parse_postfix reads a primary expression and the suffixes that apply to it:
// [], (), . , -> , ++ and --.
parse_postfix :: proc(p: ^Parser) -> NodeId {
	return parse_postfix_suffixes(p, parse_primary(p))
}

// parse_postfix_suffixes reads the suffixes that may follow a primary expression:
// [], (), . , -> , ++ and --.
parse_postfix_suffixes :: proc(p: ^Parser, start_expr: NodeId) -> NodeId {
	expr := start_expr
	for !p.failed {
		#partial switch p.tok.kind {
		case .LBracket:
			expr = parse_index_suffix(p, expr)
		case .LParen:
			if builtin := builtin_types_compatible_call(p, expr); builtin != NULL_NODE {
				expr = builtin
				break
			}
			if builtin := builtin_offsetof_call(p, expr); builtin != NULL_NODE {
				expr = builtin
				break
			}
			if builtin := builtin_va_call(p, expr); builtin != NULL_NODE {
				expr = builtin
				break
			}
			expr = parse_call_suffix(p, expr)
		case .Dot, .Arrow:
			expr = parse_member_suffix(p, expr)
		case .PlusPlus, .MinusMinus:
			op: UnaryOp = p.tok.kind == .PlusPlus ? .PostIncrement : .PostDecrement
			span := ast_span(p.ast, expr)
			parser_advance(p)
			expr = parser_node(p, span, UnaryExpr{op = op, operand = expr})
		case:
			return expr
		}
	}
	return expr
}

parse_index_suffix :: proc(p: ^Parser, array: NodeId) -> NodeId {
	start := ast_span(p.ast, array)
	parser_advance(p) // '['
	index := parse_expression(p)
	if !parser_expect(p, .RBracket) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, IndexExpr{array = array, index = index})
}

// builtin_types_compatible_call reads __builtin_types_compatible_p ( type-name ,
// type-name ), whose two arguments are types and not expressions. It returns NULL_NODE
// when the callee is not that builtin.
builtin_types_compatible_call :: proc(p: ^Parser, callee: NodeId) -> NodeId {
	name, is_name := p.ast.nodes[callee].data.(IdentExpr)
	if !is_name || name.name != "__builtin_types_compatible_p" {
		return NULL_NODE
	}
	start := ast_span(p.ast, callee)
	parser_advance(p) // '('
	first := parse_type_name(p)
	if !parser_expect(p, .Comma) {
		return NULL_NODE
	}
	second := parse_type_name(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	return ast_add_types_compatible_expr(p.ast, parser_span(p, start), first, second)
}

// builtin_offsetof_call reads __builtin_offsetof ( type-name , member-designator ),
// whose first argument is a type and not an expression. It returns NULL_NODE when
// the callee is not that builtin.
builtin_offsetof_call :: proc(p: ^Parser, callee: NodeId) -> NodeId {
	name, is_name := p.ast.nodes[callee].data.(IdentExpr)
	if !is_name || name.name != "__builtin_offsetof" {
		return NULL_NODE
	}
	start := ast_span(p.ast, callee)
	parser_advance(p) // '('
	type_name := parse_type_name(p)
	if !parser_expect(p, .Comma) {
		return NULL_NODE
	}
	designator := parse_offsetof_designator(p)
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	return ast_add_offsetof_expr(p.ast, parser_span(p, start), type_name, designator)
}

// parse_offsetof_designator reads the member a type name is walked to: a name, then
// the fields and elements after it, as in "b[2].c".
@(private = "file")
parse_offsetof_designator :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	name, ok := parser_ident(p)
	if !ok {
		return NULL_NODE
	}
	designator := parser_node(p, parser_span(p, start), IdentExpr{name = name})
	for !p.failed {
		if p.tok.kind == .Dot {
			designator = parse_member_suffix(p, designator)
			continue
		}
		if p.tok.kind == .LBracket {
			designator = parse_index_suffix(p, designator)
			continue
		}
		break
	}
	return designator
}

// builtin_va_call reads one of the three <stdarg.h> builtins, whose second
// argument of __builtin_va_arg is a type and not an expression. It returns
// NULL_NODE when the callee is not one of them.
builtin_va_call :: proc(p: ^Parser, callee: NodeId) -> NodeId {
	name := builtin_va_name(p, callee)
	if name == "" {
		return NULL_NODE
	}
	start := ast_span(p.ast, callee)
	parser_advance(p) // '('
	ap := parse_assignment(p)
	if name == "__builtin_va_arg" {
		if !parser_expect(p, .Comma) {
			return NULL_NODE
		}
		type_name := parse_type_name(p)
		if !parser_expect(p, .RParen) {
			return NULL_NODE
		}
		return ast_add_va_arg_expr(p.ast, parser_span(p, start), ap, type_name)
	}
	if name == "__builtin_va_start" && parser_accept(p, .Comma) {
		// The last named parameter, which va_start needs to know where the
		// arguments begin. Nothing reads it: the ABI says where they begin.
		_ = parse_assignment(p)
	}
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	if name == "__builtin_va_start" {
		return ast_add_va_start_expr(p.ast, span, ap)
	}
	return ast_add_va_end_expr(p.ast, span, ap)
}

// builtin_va_name is the builtin a callee names, or the empty string.
builtin_va_name :: proc(p: ^Parser, callee: NodeId) -> string {
	#partial switch data in p.ast.nodes[callee].data {
	case IdentExpr:
		name := data.name
		if name == "__builtin_va_start" || name == "__builtin_va_arg" || name == "__builtin_va_end" {
			return name
		}
	}
	return ""
}

parse_call_suffix :: proc(p: ^Parser, callee: NodeId) -> NodeId {
	start := ast_span(p.ast, callee)
	parser_advance(p) // '('
	args := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed && !parser_at(p, .RParen) {
		append(&args, parse_assignment(p))
		if !parser_accept(p, .Comma) {
			break
		}
	}
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, CallExpr{callee = callee, args = ast_add_list(p.ast, args[:])})
}

parse_member_suffix :: proc(p: ^Parser, object: NodeId) -> NodeId {
	start := ast_span(p.ast, object)
	is_arrow := p.tok.kind == .Arrow
	parser_advance(p)
	name, ok := parser_ident(p)
	if !ok {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, MemberExpr{object = object, name = name, is_arrow = is_arrow})
}

parse_primary :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	#partial switch p.tok.kind {
	case .Identifier:
		name := pool_string(p.pool, p.tok.name)
		parser_advance(p)
		return parser_node(p, start, IdentExpr{name = name})
	case .Integer:
		return parse_int_literal(p)
	case .Float:
		return parse_float_literal(p)
	case .PpNumber:
		return parse_pp_number(p)
	case .Char:
		return parse_char_literal(p)
	case .String:
		return parse_string_literal(p)
	case .LParen:
		parser_advance(p)
		inner := parse_expression(p)
		if !parser_expect(p, .RParen) {
			return NULL_NODE
		}
		return parser_node(p, parser_span(p, start), ParenExpr{inner = inner})
	case .KwGeneric:
		if !parser_requires_c11(p, "_Generic") {
			return NULL_NODE
		}
		return parse_generic(p)
	case:
		parser_error(p, "expected an expression, found %v", p.tok.kind)
		return NULL_NODE
	}
}

parse_int_literal :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	number, error := number_parse(pp_text(p.pp, p.tok))
	if problem, failed := error.?; failed {
		parser_error(p, "%s", problem.message)
		return NULL_NODE
	}
	parser_advance(p)
	return parser_node(p, span, IntLiteral{value = number.value, base = number.base, suffix = number.int_suffix})
}

// parse_pp_number is a preprocessing number that is not a constant, which is
// reported where it is read as one (6.4.4).
parse_pp_number :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	_, error := number_parse(pp_text(p.pp, p.tok))
	if problem, failed := error.?; failed {
		parser_error(p, "%s", problem.message)
	} else {
		parser_error(p, "%s is not a constant", pp_text(p.pp, p.tok))
	}
	parser_advance(p)
	return NULL_NODE
}

parse_float_literal :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	number, error := number_parse(pp_text(p.pp, p.tok))
	if problem, failed := error.?; failed {
		parser_error(p, "%s", problem.message)
		return NULL_NODE
	}
	text := pool_string(p.pool, pool_intern_string(p.pool, pp_text(p.pp, p.tok)))
	parser_advance(p)
	return parser_node(p, span, FloatLiteral{text = text, suffix = number.float_suffix, imaginary = number.imaginary})
}

parse_char_literal :: proc(p: ^Parser) -> NodeId {
	span := parser_here(p)
	prefix := encoding_prefix(pp_text(p.pp, p.tok), '\'')
	value := u32(p.tok.value)
	parser_advance(p)
	return parser_node(p, span, CharLiteral{prefix = prefix, value = value})
}

// parse_string_literal joins the adjacent string literals of one literal
// (6.4.5) into a single node.
parse_string_literal :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	prefix := encoding_prefix(pp_text(p.pp, p.tok), '"')
	b := strings.builder_make(context.temp_allocator)
	for parser_at(p, .String) {
		strings.write_string(&b, pool_string(p.pool, p.tok.name))
		parser_advance(p)
	}
	span := parser_span(p, start)
	return parser_node(p, span, StringLiteral{prefix = prefix, value = strings.to_string(b)})
}

// encoding_prefix reads the encoding prefix of a literal from its spelling.
encoding_prefix :: proc(text: string, quote: u8) -> EncodingPrefix {
	index := strings.index_byte(text, quote)
	if index <= 0 {
		return .None
	}
	switch text[:index] {
	case "L":
		return .Wide
	case "u8":
		return .Utf8
	case "u":
		return .Utf16
	case "U":
		return .Utf32
	}
	return .None
}

// parse_generic reads _Generic ( controlling-expression , association-list ).
parse_generic :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	parser_advance(p) // _Generic
	if !parser_expect(p, .LParen) {
		return NULL_NODE
	}
	controlling := parse_assignment(p)
	if !parser_expect(p, .Comma) {
		return NULL_NODE
	}
	associations := make([dynamic]NodeId, context.temp_allocator)
	for !p.failed && !parser_at(p, .RParen) {
		append(&associations, parse_generic_assoc(p))
		if !parser_accept(p, .Comma) {
			break
		}
	}
	if !parser_expect(p, .RParen) {
		return NULL_NODE
	}
	span := parser_span(p, start)
	return parser_node(p, span, GenericExpr{
		controlling = controlling,
		associations = ast_add_list(p.ast, associations[:]),
	})
}

parse_generic_assoc :: proc(p: ^Parser) -> NodeId {
	start := parser_here(p)
	type_name := NULL_NODE
	if parser_accept(p, .KwDefault) {
		type_name = NULL_NODE
	} else {
		type_name = parse_type_name(p)
	}
	if !parser_expect(p, .Colon) {
		return NULL_NODE
	}
	value := parse_assignment(p)
	span := parser_span(p, start)
	return parser_node(p, span, GenericAssoc{type = type_name, value = value})
}

// span_cover returns the smallest span that covers both a and b. A span names
// one file, so when the two are in different files it returns the first.
span_cover :: proc(a, b: Span) -> Span {
	if a.source != b.source || b.end < a.start {
		return a
	}
	return Span{source = a.source, start = min(a.start, b.start), end = max(a.end, b.end)}
}

// parse_init_declarator reads the '= initializer' of a declarator, if any.
parse_init_declarator :: proc(p: ^Parser, declarator: NodeId) -> NodeId {
	start := ast_span(p.ast, declarator)
	init := NULL_NODE
	if parser_accept(p, .Assign) {
		init = parse_initializer(p)
	}
	span := parser_span(p, start)
	return parser_node(p, span, InitDeclarator{declarator = declarator, init = init})
}
