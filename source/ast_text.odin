package main

import "core:fmt"
import "core:strings"

// The text of declarations for the AST printer. A declaration is printed the
// way it is written in C: the specifiers, then each declarator. The pieces are
// rendered from the tree, so the text always agrees with the nodes:
//
//   static const char *names[]
//   int (*compare)(const void *, const void *)
//
// Declarators are rendered from the outside in, which is exactly how C writes
// them: a declarator is what goes after the base type. "int (*f)(int)" has the
// declarator "(*f)(int)", and the printer builds it that way.

// AstDumper is what the text helpers need: the tree, the names and the file the
// nodes came from.
AstDumper :: struct {
	b:       ^strings.Builder,
	ast:     ^Ast,
	pool:    ^Pool,
	manager: ^SourceManager,
}

// ---------------------------------------------------------------------------
// Whole declarations
// ---------------------------------------------------------------------------

declaration_text :: proc(d: ^AstDumper, declaration: Declaration) -> string {
	b := strings.builder_make(context.temp_allocator)
	specs := specs_text(d, declaration.specs)
	strings.write_string(&b, specs)
	first := specs == ""
	for item in ast_list(d.ast, declaration.items) {
		init_declarator := d.ast.nodes[item].data.(InitDeclarator)
		write_separator(&b, &first)
		strings.write_string(&b, declarator_text(d, init_declarator.declarator))
	}
	return strings.to_string(b)
}

specs_text :: proc(d: ^AstDumper, specs: DeclSpecs) -> string {
	b := strings.builder_make(context.temp_allocator)
	write_specs(&b, d, specs)
	return strings.to_string(b)
}

type_name_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	if id == NULL_NODE {
		return ""
	}
	type_name := d.ast.nodes[id].data.(TypeName)
	b := strings.builder_make(context.temp_allocator)
	write_specs(&b, d, type_name.specs)
	declarator := declarator_text(d, type_name.declarator)
	if declarator != "" {
		fmt.sbprintf(&b, " %s", declarator)
	}
	return strings.to_string(b)
}

@(private = "file")
write_separator :: proc(b: ^strings.Builder, first: ^bool) {
	if !first^ {
		strings.write_byte(b, ' ')
	}
	first^ = false
}

// ---------------------------------------------------------------------------
// Specifiers
// ---------------------------------------------------------------------------

write_specs :: proc(b: ^strings.Builder, d: ^AstDumper, specs: DeclSpecs) {
	first := true
	write_storage(b, &first, specs.storage)
	if .Inline in specs.functions {
		write_separator(b, &first)
		strings.write_string(b, "inline")
	}
	if .Noreturn in specs.functions {
		write_separator(b, &first)
		strings.write_string(b, "_Noreturn")
	}
	write_qualifiers(b, &first, specs.qualifiers)
	for builtin in ast_list(d.ast, specs.builtins) {
		write_separator(b, &first)
		strings.write_string(b, builtin_keyword(d.ast.nodes[builtin].data.(BuiltinSpec).type))
	}
	if specs.type != NULL_NODE {
		write_separator(b, &first)
		strings.write_string(b, type_spec_text(d, specs.type))
	}
}

@(private = "file")
write_storage :: proc(b: ^strings.Builder, first: ^bool, storage: StorageClass) {
	text := ""
	switch storage {
	case .None:
		return
	case .Typedef:
		text = "typedef"
	case .Extern:
		text = "extern"
	case .Static:
		text = "static"
	case .ThreadLocal:
		text = "_Thread_local"
	case .Auto:
		text = "auto"
	case .Register:
		text = "register"
	}
	write_separator(b, first)
	strings.write_string(b, text)
}

write_qualifiers :: proc(b: ^strings.Builder, first: ^bool, qualifiers: TypeQualifiers) {
	if .Const in qualifiers {
		write_separator(b, first)
		strings.write_string(b, "const")
	}
	if .Volatile in qualifiers {
		write_separator(b, first)
		strings.write_string(b, "volatile")
	}
	if .Restrict in qualifiers {
		write_separator(b, first)
		strings.write_string(b, "restrict")
	}
	if .Atomic in qualifiers {
		write_separator(b, first)
		strings.write_string(b, "_Atomic")
	}
}

builtin_keyword :: proc(kind: BuiltinType) -> string {
	switch kind {
	case .Void:
		return "void"
	case .Char:
		return "char"
	case .Short:
		return "short"
	case .Int:
		return "int"
	case .Long:
		return "long"
	case .LongLong:
		return "long long"
	case .Float:
		return "float"
	case .Double:
		return "double"
	case .Signed:
		return "signed"
	case .Unsigned:
		return "unsigned"
	case .Bool:
		return "_Bool"
	case .Complex:
		return "_Complex"
	}
	return ""
}

// type_spec_text renders a struct, union, enum, typedef name or _Atomic type.
type_spec_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	#partial switch data in d.ast.nodes[id].data {
	case StructType:
		keyword := data.kind == .Union ? "union" : "struct"
		if data.name == "" {
			return keyword
		}
		return fmt.tprintf("%s %s", keyword, data.name)
	case EnumType:
		if data.name == "" {
			return "enum"
		}
		return fmt.tprintf("enum %s", data.name)
	case TypedefName:
		return data.name
	case AtomicType:
		return fmt.tprintf("_Atomic(%s)", type_name_text(d, data.type))
	case:
		return ""
	}
	return ""
}

// ---------------------------------------------------------------------------
// Declarators
// ---------------------------------------------------------------------------

declarator_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	if id == NULL_NODE {
		return ""
	}
	declarator := d.ast.nodes[id].data.(Declarator)
	b := strings.builder_make(context.temp_allocator)
	for level in ast_list(d.ast, declarator.pointer) {
		strings.write_byte(&b, '*')
		qualifiers := d.ast.nodes[level].data.(PointerLevel).qualifiers
		first := true
		write_qualifiers(&b, &first, qualifiers)
		if card(qualifiers) > 0 {
			strings.write_byte(&b, ' ')
		}
	}
	strings.write_string(&b, direct_declarator_text(d, declarator.direct))
	return strings.to_string(b)
}

direct_declarator_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	if id == NULL_NODE {
		return ""
	}
	#partial switch data in d.ast.nodes[id].data {
	case IdentDeclarator:
		return data.name
	case ParenDeclarator:
		return fmt.tprintf("(%s)", declarator_text(d, data.inner))
	case ArrayDeclarator:
		return fmt.tprintf("%s%s", direct_declarator_text(d, data.element), array_suffix_text(d, id, data))
	case FuncDeclarator:
		return fmt.tprintf("%s%s", direct_declarator_text(d, data.result), params_text(d, data))
	case:
		return ""
	}
	return ""
}

array_suffix_text :: proc(d: ^AstDumper, id: NodeId, array: ArrayDeclarator) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_byte(&b, '[')
	first := true
	if array.is_static {
		write_separator(&b, &first)
		strings.write_string(&b, "static")
	}
	write_qualifiers(&b, &first, array.qualifiers)
	if array.is_star {
		write_separator(&b, &first)
		strings.write_byte(&b, '*')
	} else if array.size != NULL_NODE {
		write_separator(&b, &first)
		strings.write_string(&b, expression_source_text(d, array.size))
	}
	strings.write_byte(&b, ']')
	return strings.to_string(b)
}

params_text :: proc(d: ^AstDumper, function: FuncDeclarator) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_byte(&b, '(')
	first := true
	for param in ast_list(d.ast, function.params) {
		if !first {
			strings.write_string(&b, ", ")
		}
		first = false
		param_decl := d.ast.nodes[param].data.(ParamDecl)
		strings.write_string(&b, specs_text(d, param_decl.specs))
		declarator := declarator_text(d, param_decl.declarator)
		if declarator != "" {
			fmt.sbprintf(&b, " %s", declarator)
		}
	}
	for name in ast_list(d.ast, function.old_names) {
		if !first {
			strings.write_string(&b, ", ")
		}
		first = false
		strings.write_string(&b, d.ast.nodes[name].data.(Name).name)
	}
	if function.is_variadic {
		if !first {
			strings.write_string(&b, ", ")
		}
		first = false
		strings.write_string(&b, "...")
	}
	strings.write_byte(&b, ')')
	return strings.to_string(b)
}

// expression_source_text is the source text of a small expression, used where
// the printer shows a value instead of a subtree, such as an array length.
@(private = "file")
expression_source_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	text := source_text_of(d, id)
	if text == "" {
		return "..."
	}
	return text
}

// ---------------------------------------------------------------------------
// Literals and operators
// ---------------------------------------------------------------------------

int_literal_text :: proc(d: ^AstDumper, literal: IntLiteral) -> string {
	b := strings.builder_make(context.temp_allocator)
	switch literal.base {
	case .Decimal:
		fmt.sbprintf(&b, "%d", literal.value)
	case .Octal:
		fmt.sbprintf(&b, "0%o", literal.value)
	case .Hex:
		fmt.sbprintf(&b, "0x%x", literal.value)
	}
	strings.write_string(&b, int_suffix_text(literal.suffix))
	return strings.to_string(b)
}

int_suffix_text :: proc(suffix: IntSuffix) -> string {
	switch suffix {
	case .None:
		return ""
	case .U:
		return "u"
	case .L:
		return "l"
	case .UL:
		return "ul"
	case .LL:
		return "ll"
	case .ULL:
		return "ull"
	}
	return ""
}

char_literal_text :: proc(d: ^AstDumper, literal: CharLiteral) -> string {
	prefix := ""
	switch literal.prefix {
	case .None:
	case .Wide:
		prefix = "L"
	case .Utf8:
		prefix = "u8"
	case .Utf16:
		prefix = "u"
	case .Utf32:
		prefix = "U"
	}
	return fmt.tprintf("%s'%s'", prefix, escape_char(literal.value))
}

string_literal_text :: proc(d: ^AstDumper, literal: StringLiteral) -> string {
	b := strings.builder_make(context.temp_allocator)
	switch literal.prefix {
	case .None:
	case .Wide:
		strings.write_byte(&b, 'L')
	case .Utf8:
		strings.write_string(&b, "u8")
	case .Utf16:
		strings.write_byte(&b, 'u')
	case .Utf32:
		strings.write_byte(&b, 'U')
	}
	strings.write_byte(&b, '"')
	for i := 0; i < len(literal.value); i += 1 {
		strings.write_string(&b, escape_byte(literal.value[i]))
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

@(private = "file")
escape_char :: proc(value: u32) -> string {
	if value < 0x80 {
		return escape_byte(u8(value))
	}
	return fmt.tprintf("\\x%x", value)
}

@(private = "file")
escape_byte :: proc(byte: u8) -> string {
	switch byte {
	case '\n':
		return "\\n"
	case '\t':
		return "\\t"
	case '\r':
		return "\\r"
	case '\\':
		return "\\\\"
	case '"':
		return "\\\""
	case '\'':
		return "\\'"
	}
	if byte < 0x20 || byte >= 0x7f {
		return fmt.tprintf("\\x%02x", byte)
	}
	return fmt.tprintf("%c", byte)
}

unary_op_name :: proc(op: UnaryOp) -> string {
	switch op {
	case .AddressOf:
		return "&"
	case .Deref:
		return "*"
	case .Plus:
		return "+"
	case .Minus:
		return "-"
	case .BitNot:
		return "~"
	case .LogicalNot:
		return "!"
	case .PreIncrement:
		return "++"
	case .PreDecrement:
		return "--"
	case .PostIncrement:
		return "++ (postfix)"
	case .PostDecrement:
		return "-- (postfix)"
	}
	return ""
}

binary_op_name :: proc(op: BinaryOp) -> string {
	switch op {
	case .Mul:
		return "*"
	case .Div:
		return "/"
	case .Mod:
		return "%"
	case .Add:
		return "+"
	case .Sub:
		return "-"
	case .ShiftLeft:
		return "<<"
	case .ShiftRight:
		return ">>"
	case .Less:
		return "<"
	case .Greater:
		return ">"
	case .LessEqual:
		return "<="
	case .GreaterEqual:
		return ">="
	case .Equal:
		return "=="
	case .NotEqual:
		return "!="
	case .BitAnd:
		return "&"
	case .BitXor:
		return "^"
	case .BitOr:
		return "|"
	case .LogicalAnd:
		return "&&"
	case .LogicalOr:
		return "||"
	}
	return ""
}

assign_op_name :: proc(op: AssignOp) -> string {
	switch op {
	case .Assign:
		return "="
	case .MulAssign:
		return "*="
	case .DivAssign:
		return "/="
	case .ModAssign:
		return "%="
	case .AddAssign:
		return "+="
	case .SubAssign:
		return "-="
	case .ShiftLeftAssign:
		return "<<="
	case .ShiftRightAssign:
		return ">>="
	case .BitAndAssign:
		return "&="
	case .BitXorAssign:
		return "^="
	case .BitOrAssign:
		return "|="
	}
	return ""
}

// field_decl_text renders one member of a struct or union the way it is
// written: the specifiers and then the declarators, bit-fields included.
field_decl_text :: proc(d: ^AstDumper, field_decl: FieldDecl) -> string {
	b := strings.builder_make(context.temp_allocator)
	specs := specs_text(d, field_decl.specs)
	if specs != "" {
		strings.write_string(&b, specs)
		strings.write_byte(&b, ' ')
	}
	first := true
	for field in ast_list(d.ast, field_decl.fields) {
		if !first {
			strings.write_string(&b, ", ")
		}
		first = false
		strings.write_string(&b, field_text(d, field))
	}
	return strings.to_string(b)
}

field_text :: proc(d: ^AstDumper, field: NodeId) -> string {
	b := strings.builder_make(context.temp_allocator)
	data := d.ast.nodes[field].data.(Field)
	strings.write_string(&b, declarator_text(d, data.declarator))
	if data.bit_width != NULL_NODE {
		fmt.sbprintf(&b, " : %s", expression_source_text(d, data.bit_width))
	}
	return strings.to_string(b)
}

// source_text_of is the source spelling of a node, used where the printer shows
// a value instead of a subtree, such as the length of an array.
source_text_of :: proc(d: ^AstDumper, id: NodeId) -> string {
	span := ast_span(d.ast, id)
	if d.manager == nil || !span_valid(d.manager, span) {
		return ""
	}
	return span_string(d.manager, span)
}

// param_decl_text renders one parameter the way it is written.
param_decl_text :: proc(d: ^AstDumper, id: NodeId) -> string {
	param := d.ast.nodes[id].data.(ParamDecl)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, specs_text(d, param.specs))
	declarator := declarator_text(d, param.declarator)
	if declarator != "" {
		fmt.sbprintf(&b, " %s", declarator)
	}
	return strings.to_string(b)
}
