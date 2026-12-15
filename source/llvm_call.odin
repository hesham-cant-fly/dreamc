package main


import "core:strings"
import "llvm"

// Function calls and the switch statement.

// llvm_call builds a call. Each argument is converted to the type of the
// parameter it fills; an argument that goes to the "..." part of the parameter
// list is converted the way C promotes it, a float to a double and anything
// shorter than an int to an int (6.5.2.2).
llvm_call :: proc(l: ^Llvm, node: NodeId, expression: CallExpr) -> llvm.LLVMValueRef {
	if llvm_fence_call(l, expression) {
		return nil
	}
	function_type, ok := llvm_call_function_type(l, node, expression.callee)
	if !ok {
		return nil
	}
	made, callee := llvm_call_target(l, expression.callee, function_type)
	values, copies := llvm_call_arguments(l, function_type, ast_list(l.c.ast, expression.args))
	result := llvm.LLVMBuildCall2(l.builder, made, callee, raw_data(values), u32(len(values)), "")
	llvm_call_copies(l, result, copies)
	if l.c.ast.nodes[node].type == TYPE_VOID {
		return nil
	}
	return result
}

// llvm_call_function_type is the type of the function a call goes to, whether the
// callee is a function or a pointer to one.
llvm_call_function_type :: proc(l: ^Llvm, node: NodeId, callee: NodeId) -> (FunctionType, bool) {
	types := &l.c.pool.types
	callee_type := types_unqualified(types, type_strip_atomic(types, l.c.ast.nodes[callee].type))
	if data, ok := types_get(types, callee_type).data.(FunctionType); ok {
		return data, true
	}
	pointer, is_pointer := types_get(types, callee_type).data.(PointerType)
	if !is_pointer {
		codegen_error(l.c, node, "this is not a function to call")
		return {}, false
	}
	data, ok := types_get(types, types_unqualified(types, pointer.pointee)).data.(FunctionType)
	if !ok {
		codegen_error(l.c, node, "this is not a function to call")
		return {}, false
	}
	return data, true
}

// llvm_call_target is the type the call is made with and the function it goes to.
// A function the program only declared without a prototype has no parameter list
// to convert the arguments to, so the call is made with the type the function
// itself has, which for a definition is what it declared.
llvm_call_target :: proc(l: ^Llvm, callee: NodeId, function_type: FunctionType) -> (made: llvm.LLVMTypeRef, value: llvm.LLVMValueRef) {
	made = llvm_type(l, types_intern(&l.c.pool.types, function_type))
	value = llvm_callee(l, callee, made)
	if !llvm_calls_function_directly(l, callee) {
		return made, value
	}
	if declared := llvm.LLVMGlobalGetValueType(value); declared != nil {
		if llvm.LLVMGetTypeKind(declared) == .Function {
			made = declared
		}
	}
	return made, value
}

// LlvmCopy is an argument that goes over as a copy in the area of the call: the
// index it ended up at among the arguments, and the type it is a copy of.
LlvmCopy :: struct {
	index:   int,
	type_id: TypeId,
}

// llvm_call_arguments converts the arguments of a call and hands back the values to
// pass, in order, with the ones that are a copy in the area of the call.
llvm_call_arguments :: proc(l: ^Llvm, function_type: FunctionType, args: []NodeId) -> (values: [dynamic]llvm.LLVMValueRef, copies: [dynamic]LlvmCopy) {
	types := &l.c.pool.types
	params := types_params(types, function_type)
	values = make([dynamic]llvm.LLVMValueRef, 0, len(args), context.temp_allocator)
	copies = make([dynamic]LlvmCopy, 0, 0, context.temp_allocator)
	for arg, index in args {
		value := llvm_value(l, arg)
		arg_type := l.c.ast.nodes[arg].type
		if index < len(params) && params[index] != TYPE_NONE {
			append(&values, llvm_convert(l, value, arg_type, params[index]))
			continue
		}
		value = llvm_promote(l, value, arg_type)
		// An aggregate handed to a variadic call goes over as one value per
		// eightbyte, in the register of its class, which is what the ABI and gcc do
		// with it (3.5.7); LLVM would spread a struct of two ints over two integer
		// registers instead, and the callee would read a different place.
		if function_type.is_variadic && llvm_variadic_argument(l, value, arg_type, &values, &copies) {
			continue
		}
		append(&values, value)
	}
	return values, copies
}

// llvm_callee is the function a call goes to: the function itself when the name
// is one, and the value of the expression otherwise.
llvm_callee :: proc(l: ^Llvm, callee: NodeId, type: llvm.LLVMTypeRef) -> llvm.LLVMValueRef {
	if ident, is_ident := l.c.ast.nodes[callee].data.(IdentExpr); is_ident {
		symbol := l.c.ast.nodes[callee].symbol
		if symbol != NO_SYMBOL {
			// A name that is a function is the function itself; a name that is a
			// variable holds a pointer, and the call goes through what it holds.
			if l.c.sema.symbols[symbol].kind == .Function {
				return llvm_function_value(l, symbol)
			}
		} else {
			if made, ok := l.globals[ident.name]; ok {
				return made
			}
			// A function the program calls without declaring it: it is named by the
			// call, and the linker finds it.
			made := llvm.LLVMAddFunction(l.module, clone_cstring(ident.name), type)
			l.globals[ident.name] = made
			return made
		}
	}
	// "(*p)()" calls what p points at: the * of a pointer to a function is the
	// function itself, so the value of p is the callee (6.5.3.2).
	inner := callee
	for {
		paren, is_paren := l.c.ast.nodes[inner].data.(ParenExpr)
		if !is_paren {
			break
		}
		inner = paren.inner
	}
	if deref, is_deref := l.c.ast.nodes[inner].data.(UnaryExpr); is_deref && deref.op == .Deref {
		return llvm_value(l, deref.operand)
	}
	return llvm_value(l, callee)
}

// llvm_calls_function_directly reports whether a call names a function rather
// than going through a pointer that holds one, which is what decides whether the
// function's own type can be asked for.
llvm_calls_function_directly :: proc(l: ^Llvm, callee: NodeId) -> bool {
	if _, is_ident := l.c.ast.nodes[callee].data.(IdentExpr); !is_ident {
		return false
	}
	symbol := l.c.ast.nodes[callee].symbol
	if symbol == NO_SYMBOL {
		return true
	}
	return l.c.sema.symbols[symbol].kind == .Function
}

// llvm_promote is the conversion an argument without a parameter type gets: the
// default argument promotions (6.5.2.2).
llvm_promote :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	if llvm_is_float(types, type_id) && type_size(types, type_id) < 8 {
		return llvm_convert(l, value, type_id, TYPE_DOUBLE)
	}
	if llvm_is_integer(types, type_id) && type_size(types, type_id) < 4 {
		return llvm_convert(l, value, type_id, TYPE_INT)
	}
	return value
}

// llvm_fence_call writes the fences this compiler provides itself. A thread fence
// orders every load and store of the thread; a signal fence only keeps the
// compiler from moving anything across it, and since each statement is generated
// in order there is nothing to emit for it.
llvm_fence_call :: proc(l: ^Llvm, expression: CallExpr) -> bool {
	data, is_name := l.c.ast.nodes[expression.callee].data.(IdentExpr)
	if !is_name {
		return false
	}
	if data.name == "__atomic_thread_fence" {
		llvm.LLVMBuildFence(l.builder, .SequentiallyConsistent, 0, "")
		return true
	}
	return data.name == "__atomic_signal_fence"
}

// llvm_switch builds a switch: one block per case, entered from the switch
// instruction, and the body filled in as the cases are reached in it.
llvm_switch :: proc(l: ^Llvm, statement: SwitchStmt) {
	after := llvm_new_block(l, "switch.end")
	// A switch inside a switch has labels of its own, so the one being built keeps
	// its own and gives back the outer one when it is done.
	outer_blocks := l.case_blocks
	outer_next := l.case_next
	l.case_blocks = make(map[NodeId]llvm.LLVMBasicBlockRef)
	l.case_next = make(map[NodeId]llvm.LLVMBasicBlockRef)
	defer {
		delete(l.case_blocks)
		delete(l.case_next)
		l.case_blocks = outer_blocks
		l.case_next = outer_next
	}
	cases: [dynamic]NodeId
	defer delete(cases)
	labels: [dynamic]NodeId
	defer delete(labels)
	llvm_collect_cases(l, statement.body, &cases, &labels)
	// Every label gets its block first, so that the one after it is known when the
	// fallthrough of each is worked out.
	for label in labels {
		l.case_blocks[label] = llvm_new_block(l, "switch.label")
	}
	for label, index in labels {
		l.case_next[label] = index + 1 < len(labels) ? l.case_blocks[labels[index + 1]] : after
	}
	default_block := after
	for label in labels {
		if _, is_default := l.c.ast.nodes[label].data.(DefaultStmt); is_default {
			default_block = l.case_blocks[label]
		}
	}
	value := llvm_value(l, statement.cond)
	instruction := llvm.LLVMBuildSwitch(l.builder, value, default_block, u32(len(cases)))
	value_type := llvm.LLVMTypeOf(value)
	for case_node in cases {
		data := l.c.ast.nodes[case_node].data.(CaseStmt)
		constant, ok := sema_constant(l.c.sema, data.value)
		if !ok {
			codegen_error(l.c, case_node, "the value of a case has to be a constant")
			continue
		}
		llvm.LLVMAddCase(instruction, llvm.LLVMConstInt(value_type, u64(constant), 1), l.case_blocks[case_node])
	}
	append(&l.breaks, after)
	llvm_switch_body(l, statement.body)
	resize(&l.breaks, len(l.breaks) - 1)
	llvm_terminate(l, after)
	llvm.LLVMPositionBuilderAtEnd(l.builder, after)
}

// llvm_switch_body builds the statements of a switch body. A label opens the
// block the switch branches to, the code that follows it runs in that block,
// and running out of it falls through to the next label: the fallthrough is
// emitted when the next label is reached, so a break in between ends the block
// first and wins.
llvm_switch_body :: proc(l: ^Llvm, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in l.c.ast.nodes[stmt].data {
	case CaseStmt:
		llvm_switch_label(l, stmt, data.body)
	case DefaultStmt:
		llvm_switch_label(l, stmt, data.body)
	case CompoundStmt:
		for item in ast_list(l.c.ast, data.items) {
			llvm_statement_block(l)
			llvm_switch_body(l, item)
		}
	case:
		llvm_statement(l, stmt)
	}
}

// llvm_switch_label opens the block of one label of the switch being built and
// fills it. A label the switch does not know, because it belongs to a switch
// nested in this one, keeps the plain statement path.
llvm_switch_label :: proc(l: ^Llvm, stmt: NodeId, body: Stmt) {
	block, known := l.case_blocks[stmt]
	if !known {
		llvm_statement(l, body)
		return
	}
	llvm_terminate(l, block)
	llvm.LLVMPositionBuilderAtEnd(l.builder, block)
	llvm_switch_body(l, body)
}

// llvm_collect_cases lists the cases and the default of a switch body, in order,
// without going into a switch of its own.
llvm_collect_cases :: proc(l: ^Llvm, stmt: NodeId, cases, labels: ^[dynamic]NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in l.c.ast.nodes[stmt].data {
	case CaseStmt:
		append(cases, stmt)
		append(labels, stmt)
		llvm_collect_cases(l, data.body, cases, labels)
	case DefaultStmt:
		append(labels, stmt)
		llvm_collect_cases(l, data.body, cases, labels)
	case CompoundStmt:
		for item in ast_list(l.c.ast, data.items) {
			llvm_collect_cases(l, item, cases, labels)
		}
	case LabeledStmt:
		llvm_collect_cases(l, data.body, cases, labels)
	case IfStmt:
		llvm_collect_cases(l, data.then_body, cases, labels)
		llvm_collect_cases(l, data.else_body, cases, labels)
	case WhileStmt:
		llvm_collect_cases(l, data.body, cases, labels)
	case DoWhileStmt:
		llvm_collect_cases(l, data.body, cases, labels)
	case ForStmt:
		llvm_collect_cases(l, data.body, cases, labels)
	}
}

// clone_cstring is a C string of a name. LLVM copies a name when it is given
// one, so this only has to live until the call returns.
clone_cstring :: proc(name: string) -> cstring {
	return strings.clone_to_cstring(name, context.temp_allocator)
}

// llvm_variadic_argument hands an aggregate argument to a variadic call over the
// way the ABI does (3.5.7) and says whether it did. An aggregate of two eightbytes
// or less goes in the registers as one value per eightbyte, in the register of its
// class, which is what gcc does with one and what LLVM's own lowering of a struct
// argument does not: it spreads a struct of two ints over two integer registers. A
// bigger one is in memory, which is a copy in the area of the call.
llvm_variadic_argument :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId, values: ^[dynamic]llvm.LLVMValueRef, copies: ^[dynamic]LlvmCopy) -> bool {
	types := &l.c.pool.types
	value_type := type_strip_atomic(types, type_id)
	_, is_record := types_get(types, value_type).data.(RecordType)
	if !is_record && !x86_is_complex(types, value_type) {
		return false
	}
	floating: [2]bool
	count := va_arg_eightbytes(types, value_type, &floating)
	if count < 0 {
		llvm_variadic_copy(l, value, value_type, values, copies)
		return true
	}
	llvm_variadic_eightbytes(l, value, value_type, count, floating, values)
	return true
}

// llvm_variadic_eightbytes hands the eightbytes of an aggregate over as values of
// their own: an integer one as an i64 and a floating point one as a double, in the
// order the ABI puts them in registers.
llvm_variadic_eightbytes :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId, count: int, floating: [2]bool, values: ^[dynamic]llvm.LLVMValueRef) {
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("argument"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	for k in 0 ..< count {
		at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
		eightbyte := llvm.LLVMBuildBitCast(l.builder, place, pointer, clone_cstring(""))
		if floating[k] {
			append(values, llvm.LLVMBuildLoad2(l.builder, llvm.LLVMDoubleTypeInContext(l.ctx), eightbyte, clone_cstring("")))
			continue
		}
		append(values, llvm.LLVMBuildLoad2(l.builder, i64, eightbyte, clone_cstring("")))
	}
}

// llvm_variadic_copy passes an aggregate the ABI puts in memory as the address of an
// object that holds it, which the byval attribute tells LLVM to copy into the area
// of the call.
llvm_variadic_copy :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId, values: ^[dynamic]llvm.LLVMValueRef, copies: ^[dynamic]LlvmCopy) {
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("argument"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	append(copies, LlvmCopy{index = len(values), type_id = type_id})
	append(values, llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring("")))
}

// llvm_call_copies marks the arguments that go over as a copy in the area of the
// call. The attribute of an argument is counted from one, since the return value is
// the one before it.
llvm_call_copies :: proc(l: ^Llvm, call: llvm.LLVMValueRef, copies: [dynamic]LlvmCopy) {
	if len(copies) == 0 {
		return
	}
	kind := llvm.LLVMGetEnumAttributeKindForName(clone_cstring("byval"), 5)
	for copy in copies {
		attribute := llvm.LLVMCreateTypeAttribute(l.ctx, kind, llvm_type(l, copy.type_id))
		llvm.LLVMAddCallSiteAttribute(call, u32(copy.index + 1), attribute)
	}
}
