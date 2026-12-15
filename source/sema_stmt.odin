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
	append(&s.gotos, Goto{
		label = pool_intern_string(s.pool, statement.label),
		node = stmt,
		vlas = clone_vla_scope(s),
	})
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
	for __index in 0 ..< (compound.items).count {
		item := ast_list_index(s.ast, compound.items, __index)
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

// SwitchLabels is what one switch has already used: the values of its cases and
// whether it has a default.
// sema_convert_constant is an integer constant converted to a type, the way a cast
// would convert it: cut to the type's width, and sign extended when the type is
// signed (6.3.1.3).
sema_convert_constant :: proc(s: ^Sema, value: i64, type_id: TypeId) -> i64 {
	types := &s.pool.types
	size := type_size(types, type_id)
	if size >= 8 || size <= 0 {
		return value
	}
	bits := u64(size) * 8
	mask := (u64(1) << bits) - 1
	truncated := u64(value) & mask
	if int, ok := types_get(types, type_id).data.(IntType); ok && int.is_signed && (truncated >> (bits - 1)) & 1 == 1 {
		return i64(truncated | ~mask)
	}
	return i64(truncated)
}

SwitchLabels :: struct {
	values:      map[i64]bool,
	has_default: bool,
	// The type a case value is converted to before it is compared with the others,
	// which is the promoted type of the controlling expression (6.8.4.2p3).
	type_id:     TypeId,
}

sema_switch :: proc(s: ^Sema, statement: SwitchStmt) {
	type_id := sema_expr(s, statement.cond)
	integer := type_strip_atomic(&s.pool.types, type_id)
	if !type_is_integer(&s.pool.types, integer) {
		sema_error(s, statement.cond, "the condition of 'switch' must be an integer, not %s", type_string(s, type_id))
	}
	s.switches += 1
	append(&s.switch_labels, SwitchLabels{type_id = sema_promote(s, statement.cond, integer)})
	sema_statement(s, statement.body)
	state := pop(&s.switch_labels)
	delete(state.values)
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
	} else if len(s.switch_labels) > 0 {
		state := &s.switch_labels[len(s.switch_labels) - 1]
		// Two labels are the same when they are the same after both are converted to
		// the type of the controlling expression: in a switch on an int, 0 and
		// 4294967296 are the same label (6.8.4.2p3).
		converted := sema_convert_constant(s, value, state.type_id)
		if _, seen := state.values[converted]; seen {
			sema_error(s, node, "another case of this switch already has the value %d", converted)
		}
		state.values[converted] = true
	}
	sema_statement(s, statement.body)
}

sema_default :: proc(s: ^Sema, node: NodeId, statement: DefaultStmt) {
	if s.switches == 0 {
		sema_error(s, node, "'default' outside of a switch")
	} else if len(s.switch_labels) > 0 {
		state := &s.switch_labels[len(s.switch_labels) - 1]
		if state.has_default {
			sema_error(s, node, "a switch may have only one 'default'")
		}
		state.has_default = true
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
	s.labels[name] = Label{node = node, vlas = clone_vla_scope(s)}
	sema_statement(s, statement.body)
}

// sema_check_gotos reports the gotos of the function whose label was never
// defined.
sema_check_gotos :: proc(s: ^Sema) {
	for jump in s.gotos {
		label, known := s.labels[jump.label]
		if !known {
			sema_error(s, jump.node, "the label '%s' is not defined in this function", sema_name(s, jump.label))
			continue
		}
		// A jump may not enter the scope of a variable length array it stands
		// outside of, since the array has no size there (6.8.6.1p1).
		for vla in label.vlas {
			if !sema_contains(vla, jump.vlas) {
				sema_error(s, jump.node, "'goto' jumps into the scope of a variable length array")
				break
			}
		}
	}
	for _, label in s.labels {
		delete(label.vlas)
	}
	for jump in s.gotos {
		delete(jump.vlas)
	}
	clear(&s.gotos)
	clear(&s.labels)
}

// clone_vla_scope copies the variable length arrays in scope, which is what a
// label and a jump keep to compare with each other.
@(private = "file")
clone_vla_scope :: proc(s: ^Sema) -> []SymbolId {
	if len(s.vla_scope) == 0 {
		return nil
	}
	copied := make([]SymbolId, len(s.vla_scope))
	copy(copied, s.vla_scope[:])
	return copied
}

// sema_contains says whether a scope holds one of the symbols.
@(private = "file")
sema_contains :: proc(symbol: SymbolId, scope: []SymbolId) -> bool {
	for other in scope {
		if other == symbol {
			return true
		}
	}
	return false
}
