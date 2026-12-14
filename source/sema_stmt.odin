package main

// Statements (ISO/IEC 9899:2011 6.8) and the checks they need.

sema_statement :: proc(s: ^Sema, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in s.ast.nodes[stmt].data {
	case CompoundStmt:
		sema_compound_statement(s, data)
	case ExprStmt:
		sema_expr_statement(s, data)
	case IfStmt:
		sema_condition(s, data.cond, "if")
		sema_statement(s, data.then_body)
		sema_statement(s, data.else_body)
	case SwitchStmt:
		sema_switch(s, data)
	case WhileStmt:
		sema_condition(s, data.cond, "while")
		sema_loop_body(s, data.body)
	case DoWhileStmt:
		sema_loop_body(s, data.body)
		sema_condition(s, data.cond, "do")
	case ForStmt:
		sema_for(s, data)
	case ReturnStmt:
		sema_return(s, stmt, data)
	case CaseStmt:
		sema_case(s, stmt, data)
	case DefaultStmt:
		sema_default(s, stmt, data)
	case GotoStmt:
		sema_goto(s, stmt, data)
	case LabeledStmt:
		sema_label(s, stmt, data)
	case ContinueStmt:
		sema_continue(s, stmt)
	case BreakStmt:
		sema_break(s, stmt)
	case StaticAssert:
		sema_static_assert(s, data)
	}
}

// sema_expr_statement checks the expression of an expression statement, when it
// has one: a lone ; is a statement of its own.
@(private = "file")
sema_expr_statement :: proc(s: ^Sema, statement: ExprStmt) {
	if statement.expr != NULL_NODE {
		sema_expr(s, statement.expr)
	}
}

@(private = "file")
sema_goto :: proc(s: ^Sema, stmt: NodeId, statement: GotoStmt) {
	append(&s.gotos, Goto{label = pool_intern_string(s.pool, statement.label), node = stmt})
}

@(private = "file")
sema_continue :: proc(s: ^Sema, stmt: NodeId) {
	if s.loops == 0 {
		sema_error(s, stmt, "'continue' outside of a loop")
	}
}

@(private = "file")
sema_break :: proc(s: ^Sema, stmt: NodeId) {
	if s.loops == 0 && s.switches == 0 {
		sema_error(s, stmt, "'break' outside of a loop or a switch")
	}
}

sema_compound_statement :: proc(s: ^Sema, compound: CompoundStmt) {
	sema_push_scope(s)
	for item in ast_list(s.ast, compound.items) {
		#partial switch data in s.ast.nodes[item].data {
		case Declaration:
			sema_declaration(s, data)
		case:
			sema_statement(s, item)
		}
	}
	sema_pop_scope(s)
}

// sema_condition checks the condition of an if, while or do statement: it has
// to be a scalar.
sema_condition :: proc(s: ^Sema, cond: NodeId, keyword: string) {
	if cond == NULL_NODE {
		return
	}
	type_id := sema_expr(s, cond)
	if !type_is_scalar(&s.pool.types, type_decay(&s.pool.types, type_id)) {
		sema_error(s, cond, "the condition of '%s' must be a scalar, not %s", keyword, type_string(s, type_id))
	}
}

sema_loop_body :: proc(s: ^Sema, body: NodeId) {
	s.loops += 1
	sema_statement(s, body)
	s.loops -= 1
}

sema_for :: proc(s: ^Sema, loop: ForStmt) {
	sema_push_scope(s)
	if loop.init != NULL_NODE {
		// A declaration is checked where it stands; an expression init is an
		// expression statement and goes through the same path as one.
		#partial switch data in s.ast.nodes[loop.init].data {
		case Declaration:
			sema_declaration(s, data)
		case ExprStmt:
			sema_expr_statement(s, data)
		}
	}
	sema_condition(s, loop.cond, "for")
	if loop.step != NULL_NODE {
		sema_expr(s, loop.step)
	}
	sema_loop_body(s, loop.body)
	sema_pop_scope(s)
}

sema_switch :: proc(s: ^Sema, statement: SwitchStmt) {
	type_id := sema_expr(s, statement.cond)
	integer := type_strip_atomic(&s.pool.types, type_id)
	if !type_is_integer(&s.pool.types, integer) {
		sema_error(s, statement.cond, "the condition of 'switch' must be an integer, not %s", type_string(s, type_id))
	}
	s.switches += 1
	sema_statement(s, statement.body)
	s.switches -= 1
}

sema_return :: proc(s: ^Sema, node: NodeId, statement: ReturnStmt) {
	if s.function == NO_SYMBOL {
		return
	}
	result := s.pool.types.types[s.symbols[s.function].type].data.(FunctionType).result
	if statement.value == NULL_NODE {
		if !type_is_void(&s.pool.types, result) {
			sema_error(s, node, "the function must return a value of type %s", type_string(s, result))
		}
		return
	}
	if type_is_void(&s.pool.types, result) {
		sema_error(s, statement.value, "a function that returns void cannot return a value")
		sema_expr(s, statement.value)
		return
	}
	value := sema_expr(s, statement.value)
	sema_check_assign(s, statement.value, result, value, "return")
}

sema_case :: proc(s: ^Sema, node: NodeId, statement: CaseStmt) {
	if s.switches == 0 {
		sema_error(s, node, "'case' outside of a switch")
	}
	value, ok := sema_constant(s, statement.value)
	if !ok {
		sema_error(s, statement.value, "a case label must be an integer constant")
	}
	_ = value
	sema_statement(s, statement.body)
}

sema_default :: proc(s: ^Sema, node: NodeId, statement: DefaultStmt) {
	if s.switches == 0 {
		sema_error(s, node, "'default' outside of a switch")
	}
	sema_statement(s, statement.body)
}

// sema_label defines a label. Labels belong to the whole function, so a second
// one with the same name is an error.
sema_label :: proc(s: ^Sema, node: NodeId, statement: LabeledStmt) {
	name := pool_intern_string(s.pool, statement.label)
	if previous, ok := s.labels[name]; ok {
		sema_error(s, node, "the label '%s' is defined twice", statement.label)
		_ = previous
	}
	s.labels[name] = node
	sema_statement(s, statement.body)
}

// sema_check_gotos reports the gotos of the function whose label was never
// defined.
sema_check_gotos :: proc(s: ^Sema) {
	for jump in s.gotos {
		if !(jump.label in s.labels) {
			sema_error(s, jump.node, "the label '%s' is not defined in this function", sema_name(s, jump.label))
		}
	}
	clear(&s.gotos)
	clear(&s.labels)
}
