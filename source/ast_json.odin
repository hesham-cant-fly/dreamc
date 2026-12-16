package main

import "core:fmt"
import "core:strings"

// The AST as JSON, what `dreamc --ast` prints. Every node is an object whose
// first member is "kind", the snake_case name of the node kind. Children are
// nested objects, lists are arrays, and the values of the leaves are there
// under their own names. A node whose type is known (after type checking, with
// --check) also has a "type" member, the type as C spells it.
//
// The output is stable on purpose: the same tree always prints the same bytes,
// so the golden tests can compare it and a diff of two runs shows the change.
// Members are in a fixed order, two spaces of indent per level, and every
// container puts one member per line.

AstJson :: struct {
	b:       ^strings.Builder,
	ast:     ^Ast,
	pool:    ^Pool,
	manager: ^SourceManager,
	// One entry per open container: whether it has no member yet.
	first:   [dynamic]bool,
}

dump_ast_json :: proc(b: ^strings.Builder, ast: ^Ast, pool: ^Pool, manager: ^SourceManager) {
	if ast.root == NULL_NODE {
		return
	}
	j := AstJson{b = b, ast = ast, pool = pool, manager = manager}
	defer delete(j.first)
	dump_json_node(&j, ast.root)
	strings.write_byte(b, '\n')
}

// ---------------------------------------------------------------------------
// The JSON writer
// ---------------------------------------------------------------------------

json_open :: proc(j: ^AstJson, open: string) {
	append(&j.first, true)
	strings.write_string(j.b, open)
}

json_close :: proc(j: ^AstJson, close: string) {
	empty := j.first[len(j.first) - 1]
	pop(&j.first)
	if !empty {
		json_newline(j)
	}
	strings.write_string(j.b, close)
}

// json_member ends the previous member, if any, and starts a new line.
json_member :: proc(j: ^AstJson) {
	first := &j.first[len(j.first) - 1]
	if !first^ {
		strings.write_byte(j.b, ',')
	}
	first^ = false
	json_newline(j)
}

json_newline :: proc(j: ^AstJson) {
	strings.write_byte(j.b, '\n')
	for _ in 0 ..< len(j.first) {
		strings.write_string(j.b, "  ")
	}
}

json_key :: proc(j: ^AstJson, name: string) {
	json_member(j)
	json_write_string(j.b, name)
	strings.write_string(j.b, ": ")
}

json_key_string :: proc(j: ^AstJson, name, value: string) {
	json_key(j, name)
	json_write_string(j.b, value)
}

// bit_builtin_name is what the printer calls each bit builtin.
bit_builtin_name :: proc(kind: BitBuiltin) -> string {
	switch kind {
	case .Bswap:
		return "bswap"
	case .Clz:
		return "clz"
	case .Ctz:
		return "ctz"
	case .Ffs:
		return "ffs"
	case .Popcount:
		return "popcount"
	}
	return "unknown"
}

json_key_int :: proc(j: ^AstJson, name: string, value: i64) {
	json_key(j, name)
	fmt.sbprintf(j.b, "%d", value)
}

json_key_bool :: proc(j: ^AstJson, name: string, value: bool) {
	json_key(j, name)
	strings.write_string(j.b, value ? "true" : "false")
}

// json_key_strings writes a member whose value is an array of strings.
json_key_strings :: proc(j: ^AstJson, name: string, values: []string) {
	json_key(j, name)
	json_open(j, "[")
	for value in values {
		json_member(j)
		json_write_string(j.b, value)
	}
	json_close(j, "]")
}

json_write_string :: proc(b: ^strings.Builder, value: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(value); i += 1 {
		switch value[i] {
		case '"':
			strings.write_string(b, "\\\"")
		case '\\':
			strings.write_string(b, "\\\\")
		case '\n':
			strings.write_string(b, "\\n")
		case '\t':
			strings.write_string(b, "\\t")
		case '\r':
			strings.write_string(b, "\\r")
		case:
			if value[i] < 0x20 {
				fmt.sbprintf(b, "\\u%04x", value[i])
			} else {
				strings.write_byte(b, value[i])
			}
		}
	}
	strings.write_byte(b, '"')
}

// ---------------------------------------------------------------------------
// Nodes
// ---------------------------------------------------------------------------

// json_node_member writes "name": { the node }, and nothing when the node is
// absent.
json_node_member :: proc(j: ^AstJson, name: string, id: NodeId) {
	if id == NULL_NODE {
		return
	}
	json_key(j, name)
	dump_json_node(j, id)
}

// json_node_list writes "name": [ the nodes ].
json_node_list :: proc(j: ^AstJson, name: string, list: List) {
	json_key(j, name)
	json_open(j, "[")
	for id in ast_list(j.ast, list) {
		json_member(j)
		dump_json_node(j, id)
	}
	json_close(j, "]")
}

// json_begin starts a node: its object and its "kind" member.
json_begin :: proc(j: ^AstJson, kind: string) {
	json_open(j, "{")
	json_key_string(j, "kind", kind)
}

// json_end closes a node, after writing its type when it has one.
json_end :: proc(j: ^AstJson, id: NodeId) {
	if id != NULL_NODE {
		type_id := j.ast.nodes[id].type
		if type_id != TYPE_NONE {
			json_key_string(j, "type", type_string_of(j, type_id))
		}
	}
	json_close(j, "}")
}

dump_json_node :: proc(j: ^AstJson, id: NodeId) {
	if id == NULL_NODE {
		return
	}
	#partial switch data in j.ast.nodes[id].data {
	case TranslationUnit:
		json_begin(j, "translation_unit")
		json_node_list(j, "decls", data.decls)
	case FunctionDef:
		dump_json_function_def(j, id, data)
	case Declaration:
		dump_json_declaration(j, id, data)
	case StaticAssert:
		json_begin(j, "static_assert")
		json_node_member(j, "condition", data.cond)
		json_node_member(j, "message", data.message)
	case Declarator:
		dump_json_declarator(j, id, data)
	case PointerLevel:
		json_begin(j, "pointer_level")
		json_key_strings(j, "qualifiers", qualifier_strings(data.qualifiers))
	case IdentDeclarator:
		json_begin(j, "ident_declarator")
		json_key_string(j, "name", data.name)
	case ParenDeclarator:
		json_begin(j, "paren_declarator")
		json_node_member(j, "inner", data.inner)
	case ArrayDeclarator:
		dump_json_array_declarator(j, id, data)
	case FuncDeclarator:
		dump_json_function_declarator(j, id, data)
	case ParamDecl:
		json_begin(j, "param_decl")
		json_key_string(j, "text", param_decl_text_of(j, id))
		json_key(j, "specs")
		dump_json_specs(j, data.specs)
		json_node_member(j, "declarator", data.declarator)
	case TypeName:
		json_begin(j, "type_name")
		json_key_string(j, "text", type_name_text_of(j, id))
		json_key(j, "specs")
		dump_json_specs(j, data.specs)
		json_node_member(j, "declarator", data.declarator)
	case StructType:
		dump_json_struct_type(j, data)
	case FieldDecl:
		dump_json_field_decl(j, data)
	case Field:
		json_begin(j, "field")
		json_node_member(j, "declarator", data.declarator)
		json_node_member(j, "bit_width", data.bit_width)
	case EnumType:
		dump_json_enum_type(j, data)
	case Enumerator:
		json_begin(j, "enumerator")
		json_key_string(j, "name", data.name)
		json_node_member(j, "value", data.value)
	case TypedefName:
		json_begin(j, "typedef_name")
		json_key_string(j, "name", data.name)
	case AtomicType:
		json_begin(j, "atomic_type")
		json_node_member(j, "type", data.type)
	case Name:
		json_begin(j, "name")
		json_key_string(j, "name", data.name)
	case InitDeclarator:
		json_begin(j, "init_declarator")
		json_node_member(j, "declarator", data.declarator)
		json_node_member(j, "init", data.init)
	case InitList:
		json_begin(j, "init_list")
		json_node_list(j, "items", data.items)
	case InitItem:
		json_begin(j, "init_item")
		json_node_list(j, "designators", data.designators)
		json_node_member(j, "value", data.value)
	case IndexDesignator:
		json_begin(j, "index_designator")
		json_node_member(j, "index", data.index)
	case FieldDesignator:
		json_begin(j, "field_designator")
		json_key_string(j, "name", data.name)
	case CompoundStmt:
		json_begin(j, "compound_stmt")
		json_node_list(j, "items", data.items)
	case ExprStmt:
		json_begin(j, "expr_stmt")
		json_node_member(j, "expr", data.expr)
	case IfStmt:
		json_begin(j, "if_stmt")
		json_node_member(j, "cond", data.cond)
		json_node_member(j, "then", data.then_body)
		json_node_member(j, "else", data.else_body)
	case SwitchStmt:
		json_begin(j, "switch_stmt")
		json_node_member(j, "cond", data.cond)
		json_node_member(j, "body", data.body)
	case WhileStmt:
		json_begin(j, "while_stmt")
		json_node_member(j, "cond", data.cond)
		json_node_member(j, "body", data.body)
	case DoWhileStmt:
		json_begin(j, "do_while_stmt")
		json_node_member(j, "body", data.body)
		json_node_member(j, "cond", data.cond)
	case ForStmt:
		json_begin(j, "for_stmt")
		json_node_member(j, "init", data.init)
		json_node_member(j, "cond", data.cond)
		json_node_member(j, "step", data.step)
		json_node_member(j, "body", data.body)
	case GotoStmt:
		json_begin(j, "goto_stmt")
		json_key_string(j, "label", data.label)
	case LabeledStmt:
		json_begin(j, "labeled_stmt")
		json_key_string(j, "label", data.label)
		json_node_member(j, "body", data.body)
	case CaseStmt:
		json_begin(j, "case_stmt")
		json_node_member(j, "value", data.value)
		json_node_member(j, "body", data.body)
	case DefaultStmt:
		json_begin(j, "default_stmt")
		json_node_member(j, "body", data.body)
	case ReturnStmt:
		json_begin(j, "return_stmt")
		json_node_member(j, "value", data.value)
	case ContinueStmt:
		json_begin(j, "continue_stmt")
	case BreakStmt:
		json_begin(j, "break_stmt")
	case IdentExpr:
		json_begin(j, "ident_expr")
		json_key_string(j, "name", data.name)
	case IntLiteral:
		dump_json_int_literal(j, data)
	case FloatLiteral:
		json_begin(j, "float_literal")
		json_key_string(j, "text", data.text)
	case CharLiteral:
		json_begin(j, "char_literal")
		json_key_int(j, "value", i64(data.value))
	case StringLiteral:
		json_begin(j, "string_literal")
		json_key_string(j, "value", data.value)
	case ParenExpr:
		json_begin(j, "paren_expr")
		json_node_member(j, "inner", data.inner)
	case IndexExpr:
		json_begin(j, "index_expr")
		json_node_member(j, "array", data.array)
		json_node_member(j, "index", data.index)
	case CallExpr:
		json_begin(j, "call_expr")
		json_node_member(j, "callee", data.callee)
		json_node_list(j, "args", data.args)
	case MemberExpr:
		json_begin(j, "member_expr")
		json_key_string(j, "operator", data.is_arrow ? "->" : ".")
		json_key_string(j, "name", data.name)
		json_node_member(j, "object", data.object)
	case UnaryExpr:
		json_begin(j, "unary_expr")
		json_key_string(j, "op", unary_op_name(data.op))
		json_node_member(j, "operand", data.operand)
	case SizeofExpr:
		json_begin(j, "sizeof_expr")
		json_node_member(j, "operand", data.operand)
	case VaStartExpr:
		json_begin(j, "va_start_expr")
		json_node_member(j, "ap", data.ap)
	case VaArgExpr:
		json_begin(j, "va_arg_expr")
		json_node_member(j, "ap", data.ap)
		json_node_member(j, "type_name", data.type)
	case VaEndExpr:
		json_begin(j, "va_end_expr")
		json_node_member(j, "ap", data.ap)
	case StrlenExpr:
		json_begin(j, "strlen_expr")
		json_node_member(j, "string", data.string)
	case TypesCompatibleExpr:
		json_begin(j, "types_compatible_expr")
		json_node_member(j, "first", data.first)
		json_node_member(j, "second", data.second)
	case TrapExpr:
		json_begin(j, "trap_expr")
		json_key_string(j, "builtin", data.unreachable ? "unreachable" : "trap")
	case MemoryBuiltinExpr:
		json_begin(j, "memory_builtin_expr")
		json_key_string(j, "builtin", data.kind == .Memcpy ? "memcpy" : data.kind == .Memmove ? "memmove" : "memset")
		json_node_member(j, "to", data.to)
		json_node_member(j, "from", data.from)
		json_node_member(j, "count", data.count)
	case BitBuiltinExpr:
		json_begin(j, "bit_builtin_expr")
		json_key_string(j, "builtin", bit_builtin_name(data.kind))
		json_key_int(j, "width", i64(data.width))
		json_node_member(j, "operand", data.operand)
	case ComplexExpr:
		json_begin(j, "complex_expr")
		json_node_member(j, "real", data.real)
		json_node_member(j, "imaginary", data.imaginary)
	case AllocaExpr:
		json_begin(j, "alloca_expr")
		json_node_member(j, "size", data.size)
	case OffsetOfExpr:
		json_begin(j, "offsetof_expr")
		json_node_member(j, "type_name", data.type)
		json_node_member(j, "designator", data.designator)
	case SizeofTypeExpr:
		json_begin(j, "sizeof_type_expr")
		json_node_member(j, "type_name", data.type)
	case AlignofExpr:
		json_begin(j, "alignof_expr")
		json_node_member(j, "type_name", data.type)
	case CastExpr:
		json_begin(j, "cast_expr")
		json_node_member(j, "type_name", data.type)
		json_node_member(j, "operand", data.operand)
	case BinaryExpr:
		json_begin(j, "binary_expr")
		json_key_string(j, "op", binary_op_name(data.op))
		json_node_member(j, "left", data.left)
		json_node_member(j, "right", data.right)
	case AssignExpr:
		json_begin(j, "assign_expr")
		json_key_string(j, "op", assign_op_name(data.op))
		json_node_member(j, "target", data.target)
		json_node_member(j, "value", data.value)
	case CondExpr:
		json_begin(j, "cond_expr")
		json_node_member(j, "cond", data.cond)
		json_node_member(j, "then", data.then_expr)
		json_node_member(j, "else", data.else_expr)
	case CommaExpr:
		json_begin(j, "comma_expr")
		json_node_list(j, "exprs", data.exprs)
	case CompoundLiteral:
		json_begin(j, "compound_literal")
		json_node_member(j, "type_name", data.type)
		json_node_member(j, "init", data.init)
	case GenericExpr:
		json_begin(j, "generic_expr")
		json_node_member(j, "controlling", data.controlling)
		json_node_list(j, "associations", data.associations)
	case GenericAssoc:
		json_begin(j, "generic_assoc")
		json_node_member(j, "type_name", data.type)
		json_node_member(j, "value", data.value)
	case BuiltinSpec:
		json_begin(j, "builtin_spec")
		json_key_string(j, "name", builtin_keyword(data.type))
	}
	json_end(j, id)
}

dump_json_function_def :: proc(j: ^AstJson, id: NodeId, data: FunctionDef) {
	json_begin(j, "function_def")
	json_key_string(j, "text", declaration_text_of(j, data.specs, data.declarator))
	json_key(j, "specs")
	dump_json_specs(j, data.specs)
	json_node_member(j, "declarator", data.declarator)
	json_node_list(j, "old_decls", data.old_decls)
	json_node_member(j, "body", data.body)
}

dump_json_declaration :: proc(j: ^AstJson, id: NodeId, data: Declaration) {
	json_begin(j, "declaration")
	json_key_string(j, "text", declaration_text_of(j, data.specs, first_declarator(j, data)))
	json_key(j, "specs")
	dump_json_specs(j, data.specs)
	json_node_list(j, "declarators", data.items)
}

// first_declarator is the declarator of the first item of a declaration, or
// NULL_NODE when it has none.
first_declarator :: proc(j: ^AstJson, declaration: Declaration) -> NodeId {
	items := ast_list(j.ast, declaration.items)
	if len(items) == 0 {
		return NULL_NODE
	}
	return j.ast.nodes[items[0]].data.(InitDeclarator).declarator
}

dump_json_specs :: proc(j: ^AstJson, specs: DeclSpecs) {
	json_open(j, "{")
	json_key_string(j, "kind", "decl_specs")
	json_key_string(j, "text", specs_text_of(j, specs))
	if specs.storage != .None {
		json_key_string(j, "storage", storage_string(specs.storage))
	}
	json_key_strings(j, "qualifiers", qualifier_strings(specs.qualifiers))
	builtins := make([dynamic]string, context.temp_allocator)
	for builtin in ast_list(j.ast, specs.builtins) {
		append(&builtins, builtin_keyword(j.ast.nodes[builtin].data.(BuiltinSpec).type))
	}
	json_key_strings(j, "builtins", builtins[:])
	json_node_member(j, "type", specs.type)
	// An alignment specifier is a part of the declaration like any other, and it
	// is only there when the source asked for one, once for each one (6.7.5).
	if len(ast_list(j.ast, specs.alignments)) > 0 {
		json_node_list(j, "alignments", specs.alignments)
	}
	json_close(j, "}")
}

dump_json_declarator :: proc(j: ^AstJson, id: NodeId, data: Declarator) {
	json_begin(j, "declarator")
	json_key_string(j, "text", declarator_text_of(j, id))
	json_node_list(j, "pointers", data.pointer)
	json_node_member(j, "direct", data.direct)
}

dump_json_array_declarator :: proc(j: ^AstJson, id: NodeId, data: ArrayDeclarator) {
	json_begin(j, "array_declarator")
	json_key_strings(j, "qualifiers", qualifier_strings(data.qualifiers))
	json_key_bool(j, "is_static", data.is_static)
	json_key_bool(j, "is_star", data.is_star)
	json_node_member(j, "element", data.element)
	json_node_member(j, "size", data.size)
}

dump_json_function_declarator :: proc(j: ^AstJson, id: NodeId, data: FuncDeclarator) {
	json_begin(j, "func_declarator")
	json_key_bool(j, "is_variadic", data.is_variadic)
	json_node_member(j, "result", data.result)
	json_node_list(j, "params", data.params)
	names := make([dynamic]string, context.temp_allocator)
	for name in ast_list(j.ast, data.old_names) {
		append(&names, j.ast.nodes[name].data.(Name).name)
	}
	json_key_strings(j, "old_names", names[:])
}

dump_json_struct_type :: proc(j: ^AstJson, data: StructType) {
	json_begin(j, data.kind == .Union ? "union_type" : "struct_type")
	if data.name != "" {
		json_key_string(j, "tag", data.name)
	}
	json_key_bool(j, "has_body", data.has_body)
	json_node_list(j, "members", data.members)
}

dump_json_field_decl :: proc(j: ^AstJson, data: FieldDecl) {
	json_begin(j, "field_decl")
	json_key_string(j, "text", field_decl_text_of(j, data))
	json_key(j, "specs")
	dump_json_specs(j, data.specs)
	json_node_list(j, "fields", data.fields)
}

dump_json_enum_type :: proc(j: ^AstJson, data: EnumType) {
	json_begin(j, "enum_type")
	if data.name != "" {
		json_key_string(j, "tag", data.name)
	}
	json_key_bool(j, "has_body", data.has_body)
	json_node_list(j, "enumerators", data.enumerators)
}

dump_json_int_literal :: proc(j: ^AstJson, data: IntLiteral) {
	json_begin(j, "int_literal")
	json_key_int(j, "value", i64(data.value))
	json_key_string(j, "base", int_base_string(data.base))
	json_key_string(j, "suffix", int_suffix_text(data.suffix))
}

int_base_string :: proc(base: IntBase) -> string {
	switch base {
	case .Decimal:
		return "decimal"
	case .Octal:
		return "octal"
	case .Hex:
		return "hex"
	}
	return "decimal"
}

storage_string :: proc(storage: StorageClass) -> string {
	switch storage {
	case .None:
		return ""
	case .Typedef:
		return "typedef"
	case .Extern:
		return "extern"
	case .Static:
		return "static"
	case .ThreadLocal:
		return "_Thread_local"
	case .Auto:
		return "auto"
	case .Register:
		return "register"
	}
	return ""
}

// qualifier_strings is the qualifiers of a declaration as text, in the order C
// writes them.
qualifier_strings :: proc(qualifiers: TypeQualifiers) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	if .Const in qualifiers {
		append(&names, "const")
	}
	if .Volatile in qualifiers {
		append(&names, "volatile")
	}
	if .Restrict in qualifiers {
		append(&names, "restrict")
	}
	if .Atomic in qualifiers {
		append(&names, "_Atomic")
	}
	return names[:]
}

// ---------------------------------------------------------------------------
// Text of the declaration nodes, which the JSON carries as a "text" member
// ---------------------------------------------------------------------------

declaration_text_of :: proc(j: ^AstJson, specs: DeclSpecs, declarator: NodeId) -> string {
	text := specs_text_of(j, specs)
	if declarator == NULL_NODE {
		return text
	}
	return fmt.tprintf("%s %s", text, declarator_text_of(j, declarator))
}

specs_text_of :: proc(j: ^AstJson, specs: DeclSpecs) -> string {
	dumper := AstDumper{b = j.b, ast = j.ast, pool = j.pool, manager = j.manager}
	return specs_text(&dumper, specs)
}

declarator_text_of :: proc(j: ^AstJson, declarator: NodeId) -> string {
	dumper := AstDumper{b = j.b, ast = j.ast, pool = j.pool, manager = j.manager}
	return declarator_text(&dumper, declarator)
}

param_decl_text_of :: proc(j: ^AstJson, id: NodeId) -> string {
	dumper := AstDumper{b = j.b, ast = j.ast, pool = j.pool, manager = j.manager}
	return param_decl_text(&dumper, id)
}

type_name_text_of :: proc(j: ^AstJson, id: NodeId) -> string {
	dumper := AstDumper{b = j.b, ast = j.ast, pool = j.pool, manager = j.manager}
	return type_name_text(&dumper, id)
}

field_decl_text_of :: proc(j: ^AstJson, field_decl: FieldDecl) -> string {
	dumper := AstDumper{b = j.b, ast = j.ast, pool = j.pool, manager = j.manager}
	return field_decl_text(&dumper, field_decl)
}

// type_string_of is the C spelling of a type, for the "type" member.
type_string_of :: proc(j: ^AstJson, id: TypeId) -> string {
	return type_text(j.pool, id)
}
