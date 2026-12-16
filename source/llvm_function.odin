package main

import "core:fmt"

import "core:strings"
import "llvm"

// Functions and statements of the LLVM backend. Every local object gets an
// alloca in the entry block of its function, so a name is a pointer to a slot
// and a load or a store is the whole of reading or writing it. Parameters are
// stored into their slots on entry, which is what makes them ordinary locals.
//
// Statements become basic blocks: a branch for an if, a loop and its back edge
// for a loop, a switch instruction for a switch, and a block per label for a
// goto.

// llvm_slot makes a slot for a fixed size temporary, in the entry block of the
// function being built. A slot made where the temporary is used would be made
// again on every pass through a loop, and the room it takes from the stack is
// only given back when the function returns, so a loop would run the stack out.
// The builder goes back to where it was once the slot is made.
llvm_slot :: proc(l: ^Llvm, ty: llvm.LLVMTypeRef, name: cstring) -> llvm.LLVMValueRef {
	resume_at := llvm.LLVMGetInsertBlock(l.builder)
	in_function := l.entry != nil
	if in_function {
		// The slot goes in front of the first thing the entry block does, and in
		// front of its terminator when the block already ends.
		if l.alloca_mark != nil {
			llvm.LLVMPositionBuilderBefore(l.builder, l.alloca_mark)
		} else if terminator := llvm.LLVMGetBasicBlockTerminator(l.entry); terminator != nil {
			llvm.LLVMPositionBuilderBefore(l.builder, terminator)
		} else {
			llvm.LLVMPositionBuilderAtEnd(l.builder, l.entry)
		}
	}
	slot := llvm.LLVMBuildAlloca(l.builder, ty, name)
	if in_function && l.alloca_mark == nil {
		l.alloca_mark = slot
	}
	if in_function {
		llvm.LLVMPositionBuilderAtEnd(l.builder, resume_at)
	}
	return slot
}

// llvm_function builds one function definition: its slots, its parameters and
// its body.
llvm_function :: proc(l: ^Llvm, node: NodeId, function: FunctionDef) {
	symbol := llvm_symbol_of(l, function.declarator)
	if symbol == NO_SYMBOL {
		return
	}
	types := &l.c.pool.types
	l.result_type = function_result_type(types, l.c.sema.symbols[symbol].type)
	l.result = llvm_abi_result(l, l.result_type)
	function_type := llvm_definition_type(l, function)
	// A call earlier in the file may already have declared the function, and the
	// definition is that same function, not a second one with the same name.
	made := llvm.LLVMGetNamedFunction(l.module, clone_cstring(llvm_name(l, symbol)))
	if made == nil {
		made = llvm.LLVMAddFunction(l.module, clone_cstring(llvm_name(l, symbol)), function_type)
	}
	l.globals[llvm_name(l, symbol)] = made
	if function.specs.storage == .Static {
		llvm.LLVMSetLinkage(made, .Internal)
	}
	l.function = made
	clear(&l.values)
	clear(&l.labels)
	clear(&l.case_blocks)
	clear(&l.case_next)
	clear(&l.vla_sizes)
	clear(&l.breaks)
	clear(&l.continues)
	// The first block of a function is the one the caller jumps into, so the block
	// the body is built in comes first and the block a return jumps to after it.
	entry := llvm.LLVMAppendBasicBlockInContext(l.ctx, made, "entry")
	l.return_block = llvm.LLVMAppendBasicBlockInContext(l.ctx, made, "return")
	l.entry = entry
	l.alloca_mark = nil
	llvm.LLVMPositionBuilderAtEnd(l.builder, entry)
	declarators: [dynamic]NodeId
	defer delete(declarators)
	llvm_parameter_declarators(l, function.declarator, &declarators)
	named: [dynamic]NodeId
	defer delete(named)
	for declarator in declarators {
		if llvm_parameter_symbol(l, declarator) != NO_SYMBOL {
			append(&named, declarator)
		}
	}
	llvm_parameters(l, named[:], llvm_definition_is_old_style(l, function))
	llvm_statement(l, function.body)
	llvm_terminate(l, l.return_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, l.return_block)
	llvm_function_result(l)
}

// llvm_function_is_variadic says whether a function type takes "..." arguments.
llvm_function_is_variadic :: proc(l: ^Llvm, type_id: TypeId) -> bool {
	data, ok := types_get(&l.c.pool.types, types_unqualified(&l.c.pool.types, type_strip_atomic(&l.c.pool.types, type_id))).data.(FunctionType)
	return ok && data.is_variadic
}

// function_result_type is the type a function type hands back.
function_result_type :: proc(types: ^Types, type_id: TypeId) -> TypeId {
	data, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(FunctionType)
	if !ok {
		return TYPE_INT
	}
	return data.result
}


// llvm_function_type is the LLVM type of a function definition, built from the
// parameters the definition declares rather than from its type, since an old
// style definition says nothing about them in its type.
// llvm_definition_is_old_style says whether a definition names its parameters
// without types, which are then given by the declarations before the body.
llvm_definition_is_old_style :: proc(l: ^Llvm, function: FunctionDef) -> bool {
	node := sema_function_declarator(l.c.sema, function.declarator)
	if node == NULL_NODE {
		return false
	}
	old, is_declarator := l.c.ast.nodes[node].data.(FuncDeclarator)
	return is_declarator && len(ast_list(l.c.ast, old.old_names)) > 0
}

llvm_definition_type :: proc(l: ^Llvm, function: FunctionDef) -> llvm.LLVMTypeRef {
	types := &l.c.pool.types
	symbol := llvm_symbol_of(l, function.declarator)
	declarators: [dynamic]NodeId
	defer delete(declarators)
	llvm_parameter_declarators(l, function.declarator, &declarators)
	old_style := llvm_definition_is_old_style(l, function)
	result := llvm_abi_result(l, function_result_type(types, l.c.sema.symbols[symbol].type))
	registers := llvm_abi_registers(result.memory)
	param_types := make([dynamic]llvm.LLVMTypeRef, context.temp_allocator)
	for declarator in declarators {
		param_symbol := llvm_parameter_symbol(l, declarator)
		if param_symbol == NO_SYMBOL {
			// The "void" of "int f(void)" declares no parameter at all (6.7.6.3).
			continue
		}
		type_id := l.c.sema.symbols[param_symbol].type
		// An old style parameter arrives as the type it is promoted to, so that is
		// the type the definition is built with; the parameter itself keeps the
		// type it was declared with and the body converts the value (6.5.2.2).
		if old_style {
			type_id = sema_promote(l.c.sema, NULL_NODE, type_id)
			if float, is_float := types_get(types, type_strip_atomic(types, type_id)).data.(FloatType); is_float && float.kind == .Float {
				type_id = TYPE_DOUBLE
			}
		}
		llvm_abi_types(l, llvm_abi_take(l, type_id, &registers), &param_types)
	}
	variadic := llvm_function_is_variadic(l, l.c.sema.symbols[symbol].type)
	if result.memory {
		// The result comes back through a pointer the caller passes first.
		first := make([dynamic]llvm.LLVMTypeRef, 0, len(param_types) + 1, context.temp_allocator)
		append(&first, llvm.LLVMPointerTypeInContext(l.ctx, 0))
		for made in param_types {
			append(&first, made)
		}
		return llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), raw_data(first), u32(len(first)), variadic ? 1 : 0)
	}
	return llvm.LLVMFunctionType(
		result.type,
		raw_data(param_types),
		u32(len(param_types)),
		variadic ? 1 : 0,
	)
}

// llvm_declare_functions declares every function the file defines before any
// body is written, so that a call made before the definition sees the type the
// definition has.
llvm_declare_functions :: proc(l: ^Llvm) {
	unit := l.c.ast.nodes[l.c.ast.root].data.(TranslationUnit)
	for decl in ast_list(l.c.ast, unit.decls) {
		data, is_function := l.c.ast.nodes[decl].data.(FunctionDef)
		if !is_function {
			continue
		}
		symbol := llvm_symbol_of(l, data.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		name := llvm_name(l, symbol)
		if llvm.LLVMGetNamedFunction(l.module, clone_cstring(name)) == nil {
			llvm.LLVMAddFunction(l.module, clone_cstring(name), llvm_definition_type(l, data))
		}
	}
}

// llvm_parameters gives each parameter a slot and stores the value it arrived
// in. The value is the one LLVM's own calling convention hands the function,
// so the ABI is LLVM's business, not this backend's.
llvm_parameters :: proc(l: ^Llvm, declarators: []NodeId, old_style: bool) {
	// A parameter of an aggregate takes more than one value over the ABI, so the
	// place in the parameter list is not the place in the declaration list. A result
	// the caller passes a pointer for takes the first place of all.
	at: u32 = l.result.memory ? 1 : 0
	registers := llvm_abi_registers(l.result.memory)
	for declarator in declarators {
		symbol := llvm_parameter_symbol(l, declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		type_id := l.c.sema.symbols[symbol].type
		if !old_style {
			param := llvm_abi_take(l, type_id, &registers)
			if param.count > 0 || param.memory {
				l.values[symbol] = llvm_abi_rebuild(l, param, at)
				llvm_abi_mark(l, l.function, param, at)
				at += u32(llvm_abi_count(param))
				continue
			}
		}
		slot := llvm_slot(l, llvm_type(l, type_id), "")
		// An old style parameter arrives as the type its argument was promoted to,
		// and is converted to the type the parameter was declared with (6.5.2.2).
		value := llvm.LLVMGetParam(l.function, at)
		if old_style {
			arrived := llvm_promoted_type(l, type_id)
			if arrived != type_id {
				value = llvm_convert(l, value, arrived, type_id)
			}
		}
		llvm.LLVMBuildStore(l.builder, value, slot)
		l.values[symbol] = slot
		at += 1
	}
}

// llvm_promoted_type is the type an old style argument arrives as: a char, a
// short, a _Bool or an enumeration as an int, and a float as a double (6.5.2.2).
llvm_promoted_type :: proc(l: ^Llvm, type_id: TypeId) -> TypeId {
	promoted := sema_promote(l.c.sema, NULL_NODE, type_id)
	types := &l.c.pool.types
	if float, is_float := types_get(types, type_strip_atomic(types, promoted)).data.(FloatType); is_float && float.kind == .Float {
		return TYPE_DOUBLE
	}
	return promoted
}

// llvm_parameter_declarators lists where each parameter of a function is
// declared, in order: the declarators of the parameter list, or the names of an
// old style (K&R) definition.
llvm_parameter_declarators :: proc(l: ^Llvm, declarator: NodeId, out: ^[dynamic]NodeId) {
	node := sema_function_declarator(l.c.sema, declarator)
	if node == NULL_NODE {
		return
	}
	function := l.c.ast.nodes[node].data.(FuncDeclarator)
	for param in ast_list(l.c.ast, function.params) {
		append(out, l.c.ast.nodes[param].data.(ParamDecl).declarator)
	}
	for name in ast_list(l.c.ast, function.old_names) {
		append(out, name)
	}
}

// llvm_parameter_symbol is the symbol a parameter was declared as. An old style
// parameter is declared by the name in its list, not by a declarator.
llvm_parameter_symbol :: proc(l: ^Llvm, declared: NodeId) -> SymbolId {
	if _, is_name := l.c.ast.nodes[declared].data.(Name); !is_name {
		return llvm_symbol_of(l, declared)
	}
	for &symbol, id in l.c.sema.symbols {
		if symbol.decl == declared {
			return SymbolId(id)
		}
	}
	return NO_SYMBOL
}

// llvm_function_result ends the function: a return of the value, or a plain
// return when it hands nothing back. Falling off the end of main is a return of
// 0, and any other function that falls off the end is not reached, but LLVM
// still needs the block to end with something.
llvm_function_result :: proc(l: ^Llvm) {
	if l.result_type == TYPE_VOID || l.result.memory {
		llvm.LLVMBuildRetVoid(l.builder)
		return
	}
	llvm.LLVMBuildRet(l.builder, llvm.LLVMConstNull(l.result.type))
}


// llvm_terminate branches to next when the block being built does not already
// end, which is what a statement that runs into the end of a block needs.
llvm_terminate :: proc(l: ^Llvm, next: llvm.LLVMBasicBlockRef) {
	block := llvm.LLVMGetInsertBlock(l.builder)
	if block != nil && llvm.LLVMGetBasicBlockTerminator(block) != nil {
		return
	}
	llvm.LLVMBuildBr(l.builder, next)
}

// llvm_statement_block puts the builder where the next statement goes. A
// statement that follows one which ended its block, such as a goto or a return,
// starts a block of its own: nothing jumps to it, and the next label or the end
// of the enclosing statement ends it.
llvm_statement_block :: proc(l: ^Llvm) {
	block := llvm.LLVMGetInsertBlock(l.builder)
	if block != nil && llvm.LLVMGetBasicBlockTerminator(block) != nil {
		llvm.LLVMPositionBuilderAtEnd(l.builder, llvm_new_block(l, "unreachable"))
	}
}

// llvm_statement builds the code of one statement.
llvm_statement :: proc(l: ^Llvm, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in l.c.ast.nodes[stmt].data {
	case CompoundStmt:
		for item in ast_list(l.c.ast, data.items) {
			llvm_statement_block(l)
			llvm_statement(l, item)
		}
	case ExprStmt:
		if data.expr != NULL_NODE {
			llvm_value(l, data.expr)
		}
	case Declaration:
		llvm_local_declaration(l, data)
	case IfStmt:
		llvm_if(l, data)
	case WhileStmt:
		llvm_while(l, data)
	case DoWhileStmt:
		llvm_do_while(l, data)
	case ForStmt:
		llvm_for(l, data)
	case SwitchStmt:
		llvm_switch(l, data)
	case BreakStmt:
		llvm_terminate(l, l.breaks[len(l.breaks) - 1])
	case ContinueStmt:
		llvm_terminate(l, l.continues[len(l.continues) - 1])
	case GotoStmt:
		llvm_terminate(l, llvm_label(l, data.label))
	case LabeledStmt:
		block := llvm_label(l, data.label)
		llvm_terminate(l, block)
		llvm.LLVMPositionBuilderAtEnd(l.builder, block)
		llvm_statement(l, data.body)
	case ReturnStmt:
		llvm_return(l, data)
	case CaseStmt:
		llvm_case(l, stmt, data.body)
	case DefaultStmt:
		llvm_case(l, stmt, data.body)
	case StaticAssert:
	// Nothing to build: it was checked.
	}
}

// llvm_case fills in the block a case or default starts: the switch instruction
// branches to it, and a body that runs out branches on to the next label, which
// is what falling out of a case means.
llvm_case :: proc(l: ^Llvm, stmt: NodeId, body: Stmt) {
	block, known := l.case_blocks[stmt]
	if !known {
		llvm_statement(l, body)
		return
	}
	llvm.LLVMPositionBuilderAtEnd(l.builder, block)
	llvm_statement(l, body)
	if next, has_next := l.case_next[stmt]; has_next {
		if llvm.LLVMGetBasicBlockTerminator(block) == nil {
			llvm.LLVMPositionBuilderAtEnd(l.builder, block)
			llvm.LLVMBuildBr(l.builder, next)
		}
	}
}

// llvm_label is the block of a label, made the first time it is needed. A goto
// that jumps forward needs it before the label is reached.
llvm_label :: proc(l: ^Llvm, name: string) -> llvm.LLVMBasicBlockRef {
	if block, ok := l.labels[name]; ok {
		return block
	}
	block := llvm.LLVMAppendBasicBlockInContext(l.ctx, l.function, "label")
	l.labels[name] = block
	return block
}

// llvm_new_block makes a block in the function being built.
llvm_new_block :: proc(l: ^Llvm, name: string) -> llvm.LLVMBasicBlockRef {
	return llvm.LLVMAppendBasicBlockInContext(l.ctx, l.function, strings.clone_to_cstring(name, context.temp_allocator))
}

// llvm_if builds the condition, the two bodies and the block after them.
llvm_if :: proc(l: ^Llvm, statement: IfStmt) {
	then_block := llvm_new_block(l, "if.then")
	after := llvm_new_block(l, "if.end")
	// A block with nothing in it still has to end, so the else block is only made
	// when there is an else body to fill it.
	else_block := after
	if statement.else_body != NULL_NODE {
		else_block = llvm_new_block(l, "if.else")
	}
	condition := llvm_condition(l, statement.cond)
	llvm.LLVMBuildCondBr(l.builder, condition, then_block, else_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, then_block)
	// A branch of an if inside a switch body may hold labels of the switch, which
	// the switch walker fills in and which the switch branches to (6.8.4.2).
	if len(l.case_blocks) > 0 {
		llvm_switch_body(l, statement.then_body)
	} else {
		llvm_statement(l, statement.then_body)
	}
	llvm_terminate(l, after)
	if statement.else_body != NULL_NODE {
		llvm.LLVMPositionBuilderAtEnd(l.builder, else_block)
		if len(l.case_blocks) > 0 {
			llvm_switch_body(l, statement.else_body)
		} else {
			llvm_statement(l, statement.else_body)
		}
		llvm_terminate(l, after)
	}
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
}

// llvm_while builds a loop: the condition first, then the body, which jumps
// back to the condition.
llvm_while :: proc(l: ^Llvm, statement: WhileStmt) {
	condition_block := llvm_new_block(l, "while.cond")
	body_block := llvm_new_block(l, "while.body")
	after := llvm_new_block(l, "while.end")
	llvm.LLVMBuildBr(l.builder, condition_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, condition_block)
	llvm.LLVMBuildCondBr(l.builder, llvm_condition(l, statement.cond), body_block, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, body_block)
	llvm_loop(l, after, condition_block, statement.body)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
}

// llvm_do_while builds a loop whose condition is at the end.
llvm_do_while :: proc(l: ^Llvm, statement: DoWhileStmt) {
	body_block := llvm_new_block(l, "do.body")
	condition_block := llvm_new_block(l, "do.cond")
	after := llvm_new_block(l, "do.end")
	llvm.LLVMBuildBr(l.builder, body_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, body_block)
	llvm_loop(l, after, condition_block, statement.body)
	llvm.LLVMPositionBuilderAtEnd(l.builder, condition_block)
	llvm.LLVMBuildCondBr(l.builder, llvm_condition(l, statement.cond), body_block, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
}

// llvm_for builds a for statement: its init runs once, then the condition, the
// body, the step, and back to the condition.
llvm_for :: proc(l: ^Llvm, statement: ForStmt) {
	if statement.init != NULL_NODE {
		#partial switch data in l.c.ast.nodes[statement.init].data {
		case Declaration:
			llvm_local_declaration(l, data)
		case ExprStmt:
			llvm_statement(l, statement.init)
		case:
			llvm_value(l, statement.init)
		}
	}
	condition_block := llvm_new_block(l, "for.cond")
	body_block := llvm_new_block(l, "for.body")
	step_block := llvm_new_block(l, "for.step")
	after := llvm_new_block(l, "for.end")
	llvm.LLVMBuildBr(l.builder, condition_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, condition_block)
	if statement.cond != NULL_NODE {
		llvm.LLVMBuildCondBr(l.builder, llvm_condition(l, statement.cond), body_block, after)
	} else {
		llvm.LLVMBuildBr(l.builder, body_block)
	}
	llvm.LLVMPositionBuilderAtEnd(l.builder, body_block)
	llvm_loop(l, after, step_block, statement.body)
	llvm.LLVMPositionBuilderAtEnd(l.builder, step_block)
	if statement.step != NULL_NODE {
		llvm_value(l, statement.step)
	}
	llvm.LLVMBuildBr(l.builder, condition_block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
}

// llvm_loop builds a loop body with what break and continue jump to.
llvm_loop :: proc(l: ^Llvm, after, next: llvm.LLVMBasicBlockRef, body: Stmt) {
	append(&l.breaks, after)
	append(&l.continues, next)
	// A loop inside a switch body may hold labels of the switch, which is Duff's
	// device: the labels split the body into the blocks the switch branches to, and
	// the block the body starts in falls into the first of them (6.8.4.2, 6.8.4.4).
	if len(l.case_blocks) > 0 {
		llvm_switch_body(l, body)
	} else {
		llvm_statement(l, body)
	}
	resize(&l.breaks, len(l.breaks) - 1)
	resize(&l.continues, len(l.continues) - 1)
	llvm_terminate(l, next)
}

// llvm_return hands back the value of the return statement, or nothing.
llvm_return :: proc(l: ^Llvm, statement: ReturnStmt) {
	if statement.value == NULL_NODE || l.result_type == TYPE_VOID {
		llvm.LLVMBuildRetVoid(l.builder)
		return
	}
	value := llvm_convert(l, llvm_value(l, statement.value), l.c.ast.nodes[statement.value].type, l.result_type)
	// An aggregate bigger than two eightbytes goes into the object the caller pointed
	// at, and an aggregate that fits is handed back as its eightbytes (3.2.3).
	if l.result.memory {
		llvm_abi_store_result(l, value, l.result_type)
		llvm.LLVMBuildRetVoid(l.builder)
		return
	}
	llvm.LLVMBuildRet(l.builder, llvm_abi_result_handed(l, value, l.result, l.result_type))
}
