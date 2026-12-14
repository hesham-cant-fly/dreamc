package main

import "core:fmt"
import "core:strings"

// Pretty printer for the AST, what `dreamc --ast` prints.
//
// Declarations are shown the way they are written in C: one line with the
// specifiers and the declarators, in the order of the source. The bodies of
// structs, enums, functions and initializers are shown as children, so the
// shape of the tree is still visible. Everything else is one line per node,
// with the payload of the node beside it:
//
//   translation_unit
//     function_def int main(int argc, char **argv)
//       compound_stmt
//         return_stmt
//           int_literal 0
//
// Two spaces of indent per level.

AstDumper :: struct {
	b:       ^strings.Builder,
	ast:     ^Ast,
	pool:    ^Pool,
	manager: ^SourceManager,
	depth:   int,
}

dump_ast :: proc(b: ^strings.Builder, ast: ^Ast, pool: ^Pool, manager: ^SourceManager) {
	if ast.root == NULL_NODE {
		return
	}
	dumper := AstDumper{b = b, ast = ast, pool = pool, manager = manager}
	dump_node(&dumper, ast.root)
}

// ---------------------------------------------------------------------------
// Lines
// ---------------------------------------------------------------------------

dump_line :: proc(d: ^AstDumper, format: string, args: ..any) {
	for _ in 0 ..< d.depth {
		strings.write_string(d.b, "  ")
	}
	fmt.sbprintf(d.b, format, ..args)
	strings.write_byte(d.b, '\n')
}

// dump_child prints a node one level down.
dump_child :: proc(d: ^AstDumper, id: NodeId, label: string = "") {
	if id == NULL_NODE {
		return
	}
	d.depth += 1
	if label != "" {
		dump_line(d, "%s", label)
		d.depth += 1
	}
	dump_node(d, id)
	if label != "" {
		d.depth -= 1
	}
	d.depth -= 1
}

dump_children :: proc(d: ^AstDumper, list: List) {
	for id in ast_list(d.ast, list) {
		dump_child(d, id)
	}
}

// ---------------------------------------------------------------------------
// The walk
// ---------------------------------------------------------------------------

dump_node :: proc(d: ^AstDumper, id: NodeId) {
	if id == NULL_NODE {
		return
	}
	#partial switch data in d.ast.nodes[id].data {
	case TranslationUnit:
		dump_line(d, "translation_unit")
		dump_children(d, data.decls)
	case FunctionDef:
		dump_function_def(d, data)
	case Declaration:
		dump_declaration(d, data)
	case StaticAssert:
		dump_line(d, "static_assert")
		dump_child(d, data.cond)
	case CompoundStmt:
		dump_line(d, "compound_stmt")
		dump_children(d, data.items)
	case ExprStmt:
		dump_line(d, "expr_stmt")
		dump_child(d, data.expr)
	case IfStmt:
		dump_line(d, "if_stmt")
		dump_child(d, data.cond, "cond")
		dump_child(d, data.then_body, "then")
		dump_child(d, data.else_body, "else")
	case SwitchStmt:
		dump_line(d, "switch_stmt")
		dump_child(d, data.cond, "cond")
		dump_child(d, data.body, "body")
	case WhileStmt:
		dump_line(d, "while_stmt")
		dump_child(d, data.cond, "cond")
		dump_child(d, data.body, "body")
	case DoWhileStmt:
		dump_line(d, "do_while_stmt")
		dump_child(d, data.body, "body")
		dump_child(d, data.cond, "cond")
	case ForStmt:
		dump_line(d, "for_stmt")
		dump_child(d, data.init, "init")
		dump_child(d, data.cond, "cond")
		dump_child(d, data.step, "step")
		dump_child(d, data.body, "body")
	case GotoStmt:
		dump_line(d, "goto_stmt %s", data.label)
	case LabeledStmt:
		dump_line(d, "labeled_stmt %s", data.label)
		dump_child(d, data.body)
	case CaseStmt:
		dump_line(d, "case_stmt")
		dump_child(d, data.value, "value")
		dump_child(d, data.body, "body")
	case DefaultStmt:
		dump_line(d, "default_stmt")
		dump_child(d, data.body, "body")
	case ReturnStmt:
		dump_line(d, "return_stmt")
		dump_child(d, data.value)
	case ContinueStmt:
		dump_line(d, "continue_stmt")
	case BreakStmt:
		dump_line(d, "break_stmt")
	case IdentExpr:
		dump_line(d, "ident_expr %s", data.name)
	case IntLiteral:
		dump_line(d, "int_literal %s", int_literal_text(d, data))
	case FloatLiteral:
		dump_line(d, "float_literal %s", data.text)
	case CharLiteral:
		dump_line(d, "char_literal %s", char_literal_text(d, data))
	case StringLiteral:
		dump_line(d, "string_literal %s", string_literal_text(d, data))
	case ParenExpr:
		dump_line(d, "paren_expr")
		dump_child(d, data.inner)
	case IndexExpr:
		dump_line(d, "index_expr")
		dump_child(d, data.array, "array")
		dump_child(d, data.index, "index")
	case CallExpr:
		dump_line(d, "call_expr")
		dump_child(d, data.callee, "callee")
		dump_children_labeled(d, data.args, "arg")
	case MemberExpr:
		operator := data.is_arrow ? "->" : "."
		dump_line(d, "member_expr %s%s", operator, data.name)
		dump_child(d, data.object, "object")
	case UnaryExpr:
		dump_line(d, "unary_expr %s", unary_op_name(data.op))
		dump_child(d, data.operand)
	case SizeofExpr:
		dump_line(d, "sizeof_expr")
		dump_child(d, data.operand)
	case SizeofTypeExpr:
		dump_line(d, "sizeof_type_expr %s", type_name_text(d, data.type))
	case AlignofExpr:
		dump_line(d, "alignof_expr %s", type_name_text(d, data.type))
	case CastExpr:
		dump_line(d, "cast_expr (%s)", type_name_text(d, data.type))
		dump_child(d, data.operand)
	case BinaryExpr:
		dump_line(d, "binary_expr %s", binary_op_name(data.op))
		dump_child(d, data.left)
		dump_child(d, data.right)
	case AssignExpr:
		dump_line(d, "assign_expr %s", assign_op_name(data.op))
		dump_child(d, data.target, "target")
		dump_child(d, data.value, "value")
	case CondExpr:
		dump_line(d, "cond_expr")
		dump_child(d, data.cond, "cond")
		dump_child(d, data.then_expr, "then")
		dump_child(d, data.else_expr, "else")
	case CommaExpr:
		dump_line(d, "comma_expr")
		dump_children(d, data.exprs)
	case CompoundLiteral:
		dump_line(d, "compound_literal (%s)", type_name_text(d, data.type))
		dump_child(d, data.init)
	case GenericExpr:
		dump_line(d, "generic_expr")
		dump_child(d, data.controlling, "controlling")
		dump_children(d, data.associations)
	case GenericAssoc:
		if data.type == NULL_NODE {
			dump_line(d, "generic_assoc default")
		} else {
			dump_line(d, "generic_assoc %s", type_name_text(d, data.type))
		}
		dump_child(d, data.value)
	case InitList:
		dump_line(d, "init_list")
		dump_children(d, data.items)
	case InitItem:
		dump_line(d, "init_item")
		for designator in ast_list(d.ast, data.designators) {
			dump_child(d, designator)
		}
		dump_child(d, data.value)
	case IndexDesignator:
		dump_line(d, "index_designator")
		dump_child(d, data.index)
	case FieldDesignator:
		dump_line(d, "field_designator .%s", data.name)
	case TypeName:
		dump_line(d, "type_name %s", type_name_text(d, id))
	case StructType:
		dump_struct_type(d, data)
	case EnumType:
		dump_enum_type(d, data)
	case FieldDecl:
		dump_line(d, "field_decl %s", field_decl_text(d, data))
		dump_type_body(d, data.specs.type)
		for field in ast_list(d.ast, data.fields) {
			bit_width := d.ast.nodes[field].data.(Field).bit_width
			if bit_width != NULL_NODE {
				dump_child(d, bit_width, "bit_width")
			}
		}
	case Enumerator:
		dump_line(d, "enumerator %s", data.name)
		dump_child(d, data.value, "value")
	case Field, Declarator, PointerLevel, IdentDeclarator,
	     ParenDeclarator, ArrayDeclarator, FuncDeclarator, ParamDecl, Name,
	     InitDeclarator, BuiltinSpec, TypedefName, AtomicType:
		// These are always shown as text by their parent, never on their own.
		dump_line(d, "%s", source_text_of(d, id))
	}
}

dump_children_labeled :: proc(d: ^AstDumper, list: List, label: string) {
	for id in ast_list(d.ast, list) {
		dump_child(d, id, label)
	}
}

dump_function_def :: proc(d: ^AstDumper, data: FunctionDef) {
	declarator := declarator_text(d, data.declarator)
	dump_line(d, "function_def %s %s", specs_text(d, data.specs), declarator)
	if data.specs.type != NULL_NODE {
		dump_type_body(d, data.specs.type)
	}
	for decl in ast_list(d.ast, data.old_decls) {
		dump_child(d, decl)
	}
	dump_child(d, data.body)
}

dump_declaration :: proc(d: ^AstDumper, data: Declaration) {
	dump_line(d, "declaration %s", declaration_text(d, data))
	dump_type_body(d, data.specs.type)
	for item in ast_list(d.ast, data.items) {
		init_declarator := d.ast.nodes[item].data.(InitDeclarator)
		dump_child(d, init_declarator.init, "init")
	}
}

// dump_type_body prints the members of a struct, union or enum that the
// declaration defines, since the line of the declaration only names it.
dump_type_body :: proc(d: ^AstDumper, type_id: NodeId) {
	if type_id == NULL_NODE {
		return
	}
	#partial switch data in d.ast.nodes[type_id].data {
	case StructType:
		if data.has_body {
			dump_members(d, data.members)
		}
	case EnumType:
		if data.has_body {
			for enumerator in ast_list(d.ast, data.enumerators) {
				dump_child(d, enumerator)
			}
		}
	}
}

dump_struct_type :: proc(d: ^AstDumper, data: StructType) {
	dump_line(d, "%s %s", data.kind == .Union ? "union" : "struct", data.name)
	dump_members(d, data.members)
}

dump_members :: proc(d: ^AstDumper, members: List) {
	for member in ast_list(d.ast, members) {
		dump_child(d, member)
	}
}

dump_enum_type :: proc(d: ^AstDumper, data: EnumType) {
	dump_line(d, "enum %s", data.name)
	for enumerator in ast_list(d.ast, data.enumerators) {
		dump_child(d, enumerator)
	}
}

// source_text_of is the source spelling of a node, used for the nodes that are
// only ever shown as text.
source_text_of :: proc(d: ^AstDumper, id: NodeId) -> string {
	span := ast_span(d.ast, id)
	if d.manager == nil || !span_valid(d.manager, span) {
		return ""
	}
	return span_string(d.manager, span)
}
