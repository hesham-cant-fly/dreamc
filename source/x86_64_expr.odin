package main

import "core:fmt"
import "core:strings"

// Expressions and initializers of the x86-64 backend. Every expression leaves
// its value in %rax, widened to 64 bits; x86_addr leaves the address of an
// object in %rax.

// ---------------------------------------------------------------------------
// Loading and storing
// ---------------------------------------------------------------------------

// x86_load reads the object at the address in %rax into %rax, widened.
x86_load :: proc(f: ^X86, type_id: TypeId) {
	types := &f.c.pool.types
	size := type_size(types, type_id)
	signed := x86_is_signed(types, type_id)
	switch size {
	case 1:
		x86_emit(f, signed ? "movsbq (%%rax), %%rax" : "movzbq (%%rax), %%rax")
	case 2:
		x86_emit(f, signed ? "movswq (%%rax), %%rax" : "movzwq (%%rax), %%rax")
	case 4:
		x86_emit(f, signed ? "movslq (%%rax), %%rax" : "movl (%%rax), %%eax")
	case:
		x86_emit(f, "movq (%%rax), %%rax")
	}
}

// x86_store writes the value in %rax to the object at the address in %rcx.
x86_store :: proc(f: ^X86, type_id: TypeId) {
	size := type_size(&f.c.pool.types, type_id)
	switch size {
	case 1:
		x86_emit(f, "movb %%al, (%%rcx)")
	case 2:
		x86_emit(f, "movw %%ax, (%%rcx)")
	case 4:
		x86_emit(f, "movl %%eax, (%%rcx)")
	case:
		x86_emit(f, "movq %%rax, (%%rcx)")
	}
}

// x86_store_local writes the value in %rax to the slot of a local.
x86_store_local :: proc(f: ^X86, type_id: TypeId, symbol: SymbolId) {
	at := x86_local_operand(f, symbol, "%r10")
	size := type_size(&f.c.pool.types, type_id)
	switch size {
	case 1:
		x86_emit(f, "movb %%al, %s", at)
	case 2:
		x86_emit(f, "movw %%ax, %s", at)
	case 4:
		x86_emit(f, "movl %%eax, %s", at)
	case:
		x86_emit(f, "movq %%rax, %s", at)
	}
}

// x86_load_local reads the slot of a local into %rax.
x86_load_local :: proc(f: ^X86, type_id: TypeId, symbol: SymbolId) {
	at := x86_local_operand(f, symbol, "%r10")
	types := &f.c.pool.types
	size := type_size(types, type_id)
	signed := x86_is_signed(types, type_id)
	switch size {
	case 1:
		x86_emit(f, signed ? "movsbq %s, %%rax" : "movzbq %s, %%rax", at)
	case 2:
		x86_emit(f, signed ? "movswq %s, %%rax" : "movzwq %s, %%rax", at)
	case 4:
		x86_emit(f, signed ? "movslq %s, %%rax" : "movl %s, %%eax", at)
	case:
		x86_emit(f, "movq %s, %%rax", at)
	}
}

// x86_is_signed reports whether a type holds signed values, which is what
// decides between a sign extending and a zero extending load.
// x86_is_bool reports whether a type is _Bool, whose value is always 0 or 1.
x86_is_bool :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, type_strip_atomic(types, type_id)).data.(BoolType)
	return ok
}

x86_is_signed :: proc(types: ^Types, type_id: TypeId) -> bool {
	#partial switch data in types_get(types, type_id).data {
	case IntType:
		return data.is_signed
	case BoolType:
		return false
	case PointerType, ArrayType, FunctionType:
		return false
	}
	return true
}

// ---------------------------------------------------------------------------
// Addresses
// ---------------------------------------------------------------------------

// x86_addr computes the address of an object into %rax.
x86_addr :: proc(f: ^X86, node: NodeId) {
	#partial switch data in f.c.ast.nodes[node].data {
	// The value of an assignment, a conditional or a comma is already the address of
	// the object it stands for, so there is no address to take: it is read instead
	// (6.5.16p3, 6.5.15p4).
	case AssignExpr, CommaExpr:
		x86_expr(f, node)
		return
	case IdentExpr:
		x86_ident_addr(f, node, data)
		return
	case IndexExpr:
		x86_index_addr(f, node, data)
		return
	case MemberExpr:
		x86_member_addr(f, node, data)
		return
	case UnaryExpr:
		if data.op == .Deref {
			x86_expr(f, data.operand)
			return
		}
	case ParenExpr:
		x86_addr(f, data.inner)
		return
	case CallExpr:
		// A call that hands back an aggregate leaves the address of the result in
		// %rax, so the result can be read or copied like any other object.
		x86_call(f, node, data)
		return
	case CondExpr:
		// A conditional whose sides are aggregates is the object the chosen side
		// names, and writing it leaves that object's address in %rax (6.5.15).
		if x86_by_value_size(f, f.c.ast.nodes[node].type) > 0 {
			x86_expr(f, node)
			return
		}
	case StringLiteral:
		// The characters of a string literal are an array, and its label is its
		// address, which is what indexing one needs.
		x86_emit(f, "leaq %s(%%rip), %%rax", codegen_string_label(f.c, data.value))
		return
	case VaArgExpr:
		// An aggregate read out of a va_list is left where it stands, and the value
		// of the expression is its address.
		x86_va_arg(f, node, data)
		return
	case CompoundLiteral:
		// A compound literal is an object with no name, so it lives in the frame
		// slot set aside for it and the address of that slot is its address.
		x86_emit(f, "leaq -%d(%%rbp), %%rax", f.temp_slots[node])
		x86_emit(f, "pushq %%rax")
		x86_zero_address(f, int(type_size(&f.c.pool.types, f.c.ast.nodes[node].type)))
		x86_init_list(f, f.c.ast.nodes[data.init].data.(InitList), f.c.ast.nodes[node].type, 0)
		x86_emit(f, "popq %%rax")
		return
	}
	codegen_error(f.c, node, "this is not an object that has an address")
	x86_emit(f, "xorq %%rax, %%rax")
}

// x86_tls_address leaves the address of a thread-local object in %rax: the thread
// pointer, which is at %fs:0, plus the object's distance from the end of the block.
x86_tls_address :: proc(f: ^X86, label: string) {
	x86_emit(f, "movq __tls_thread_pointer(%%rip), %%rax")
	x86_emit(f, "leaq %s@tpoff(%%rax), %%rax", label)
}

x86_ident_addr :: proc(f: ^X86, node: NodeId, expression: IdentExpr) {
	symbol := f.c.ast.nodes[node].symbol
	// __func__ is the name of the function, which is a string in the module rather
	// than an object in the frame (6.4.2.2).
	if symbol != NO_SYMBOL && f.c.sema.symbols[symbol].function_name {
		x86_emit(f, "leaq %s(%%rip), %%rax", codegen_string_label(f.c, pool_string(f.c.pool, f.c.sema.symbols[symbol].link_name)))
		return
	}
	// A VLA's slot holds where it is, not the object itself.
	if _, is_vla := f.vla_sizes[symbol]; is_vla {
		x86_emit(f, "movq -%d(%%rbp), %%rax", f.frame[symbol])
		return
	}
	if symbol != NO_SYMBOL && symbol in f.frame {
		x86_local_address(f, symbol, "%rax")
		return
	}
	// A thread-local object is a distance from the thread pointer, which %fs:0
	// holds: the segment register itself can not be read.
	if _, is_tls := f.tls[expression.name]; is_tls {
		x86_tls_address(f, expression.name)
		return
	}
	// A global variable, a string literal or a function: its name is its label, and
	// an object with static storage duration declared in a block is emitted under
	// the name the checker gave it.
	label := expression.name
	if symbol := f.c.ast.nodes[node].symbol; symbol != NO_SYMBOL {
		if f.c.sema.symbols[symbol].block_static {
			label = x86_symbol_label(f, symbol)
		}
	}
	x86_emit(f, "leaq %s(%%rip), %%rax", label)
}

x86_index_addr :: proc(f: ^X86, node: NodeId, expression: IndexExpr) {
	types := &f.c.pool.types
	array_type := f.c.ast.nodes[expression.array].type
	element := x86_element_type(types, array_type)
	// The address of the array itself, which is the pointer it decays to.
	if type_is_array(types, array_type) {
		x86_addr(f, expression.array)
	} else {
		x86_expr(f, expression.array)
	}
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.index)
	if x86_is_vla_type(f, element) {
		// The size of an element is a value: the index is kept and the size worked
		// out beside it.
		x86_emit(f, "pushq %%rax")
		x86_type_size_expr(f, element)
		x86_emit(f, "popq %%rcx")
		x86_emit(f, "imulq %%rcx, %%rax")
	} else if size := type_size(types, element); size != 1 {
		x86_emit(f, "imulq $%d, %%rax", size)
	}
	x86_emit(f, "popq %%rcx")
	x86_emit(f, "addq %%rcx, %%rax")
	_ = node
}

// x86_element_type is the type an index of an array or pointer selects.
x86_element_type :: proc(types: ^Types, type_id: TypeId) -> TypeId {
	#partial switch data in types_get(types, type_id).data {
	case PointerType:
		return data.pointee
	case ArrayType:
		return data.element
	}
	return TYPE_INT
}

// x86_member_addr is the address of a member: the object plus the offset of the
// member in it.
x86_member_addr :: proc(f: ^X86, node: NodeId, expression: MemberExpr) {
	types := &f.c.pool.types
	object_type := f.c.ast.nodes[expression.object].type
	if expression.is_arrow {
		x86_expr(f, expression.object)
		object_type = x86_element_type(types, object_type)
	} else {
		x86_addr(f, expression.object)
	}
	record, ok := types_get(types, object_type).data.(RecordType)
	if !ok {
		codegen_error(f.c, node, "this is not a struct or union")
		return
	}
	name := pool_intern_string(f.c.pool, expression.name)
	path := make([dynamic]int, context.temp_allocator)
	if record_field_path(types, record, name, &path) {
		offset := record_field_offset(types, record, path[:])
		if offset > 0 {
			x86_emit(f, "addq $%d, %%rax", offset)
		}
		return
	}
	codegen_error(f.c, node, "there is no member named '%s'", expression.name)
}

// ---------------------------------------------------------------------------
// Expressions
// ---------------------------------------------------------------------------

// x86_expr writes the code of an expression, leaving its value in %rax.
x86_expr :: proc(f: ^X86, node: NodeId) {
	if node == NULL_NODE {
		return
	}
	x86_expr_innermost(f, node)
	// A float is held in %xmm0 as a double here, so its value is rounded to single
	// precision after every operation. Rounding at each step is what makes float
	// arithmetic come out the way C says: the exact result of +, - and * on two
	// float values fits in a double, so rounding once from there is rounding once
	// from the exact value (6.3.1.1p2, 6.5.5).
	if x86_is_float(&f.c.pool.types, f.c.ast.nodes[node].type) && type_size(&f.c.pool.types, f.c.ast.nodes[node].type) == 4 {
		x86_emit(f, "cvtsd2ss %%xmm0, %%xmm0")
		x86_emit(f, "cvtss2sd %%xmm0, %%xmm0")
	}
}

// x86_expr_innermost is x86_expr without the rounding a float value gets.
x86_expr_innermost :: proc(f: ^X86, node: NodeId) {
	// A long double does not fit in a register here: its value is the object it
	// lives in, so what an expression of that type leaves is its address.
	if x86_is_long_double(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_long_double_expr(f, node)
		return
	}
	#partial switch data in f.c.ast.nodes[node].data {
	case IdentExpr:
		x86_ident_expr(f, node, data)
	case IntLiteral:
		x86_emit(f, "movq $%d, %%rax", i64(data.value))
	case CharLiteral:
		x86_emit(f, "movq $%d, %%rax", data.value)
	case FloatLiteral:
		x86_float_literal(f, node, data)
	case StringLiteral:
		x86_string_literal(f, data)
	case ParenExpr:
		x86_expr(f, data.inner)
	case IndexExpr:
		// An index that selects a whole row of a two dimensional array stands for a
		// pointer to its first element, so what it stands for is the address of the
		// row and not what is stored there (6.3.2.1).
		if type_is_array(&f.c.pool.types, f.c.ast.nodes[node].type) {
			x86_addr(f, node)
			return
		}
		x86_load_object(f, node)
	case MemberExpr:
		if x86_is_bit_field(f, node) {
			x86_load_bit_field(f, node, data)
			return
		}
		// An array member stands for a pointer to its first element (6.3.2.1), and a
		// complex value is the address of the object that holds it, so neither is read
		// out of the place it stands in.
		if type_id := f.c.ast.nodes[node].type; type_is_array(&f.c.pool.types, type_id) || x86_is_complex(&f.c.pool.types, type_id) {
			x86_addr(f, node)
			return
		}
		x86_load_object(f, node)
	case UnaryExpr:
		x86_unary(f, node, data)
	case CastExpr:
		x86_cast(f, node, data.operand, f.c.ast.nodes[data.operand].type, f.c.ast.nodes[node].type)
	case BinaryExpr:
		x86_binary(f, node, data)
	case AssignExpr:
		x86_assign(f, node, data)
	case CondExpr:
		x86_cond(f, node, data)
	case CommaExpr:
		x86_comma_expr(f, data)
	case CallExpr:
		x86_call(f, node, data)
	case GenericExpr:
		x86_generic_expr(f, node, data)
	case SizeofExpr:
		x86_sizeof_expr(f, data)
	case SizeofTypeExpr:
		x86_sizeof_type_expr(f, data)
	case AlignofExpr:
		x86_alignof_expr(f, data)
	case VaStartExpr:
		x86_va_start(f, data)
	case VaArgExpr:
		x86_va_arg(f, node, data)
	case VaEndExpr:
		x86_va_end(f, data)
	case StrlenExpr:
		x86_strlen(f, data)
		return
	case TrapExpr:
		// ud2 stops the machine, which is what both of them ask for: a trap that the
		// operating system turns into a fault.
		x86_emit(f, "ud2")
		return
	case MemoryBuiltinExpr:
		x86_memory_builtin(f, data)
		return
	case BitBuiltinExpr:
		x86_bit_builtin(f, node, data)
		return
	case ComplexExpr:
		x86_complex_value(f, node, data)
		return
	case AllocaExpr:
		x86_alloca(f, data)
		return
	case CompoundLiteral:
		// The literal is an object, so its value is what its address holds. An
		// aggregate stays an address, which is how every aggregate value travels,
		// and so does an array, which stands for a pointer to its first element
		// (6.3.2.1).
		x86_addr(f, node)
		if x86_by_value_size(f, f.c.ast.nodes[node].type) == 0 && !type_is_array(&f.c.pool.types, f.c.ast.nodes[node].type) {
			x86_load_typed(f, f.c.ast.nodes[node].type)
		}
	case:
		codegen_error(f.c, node, "this expression is not supported by this backend yet")
	}
}

// x86_generic_expr generates the association of a _Generic that the checker
// chose: it typed that one and left the others untyped.
@(private = "file")
x86_generic_expr :: proc(f: ^X86, node: NodeId, expression: GenericExpr) {
	for association in ast_list(f.c.ast, expression.associations) {
		data := f.c.ast.nodes[association].data.(GenericAssoc)
		if f.c.ast.nodes[data.value].type != TYPE_NONE {
			x86_expr(f, data.value)
			return
		}
	}
	codegen_error(f.c, node, "this _Generic has no association to generate")
}

@(private = "file")
x86_string_literal :: proc(f: ^X86, expression: StringLiteral) {
	label := codegen_string_label(f.c, expression.value)
	x86_emit(f, "leaq %s(%%rip), %%rax", label)
}

// x86_load_object loads the object that an lvalue expression names.
@(private = "file")
x86_load_object :: proc(f: ^X86, node: NodeId) {
	x86_addr(f, node)
	x86_load_typed(f, f.c.ast.nodes[node].type)
}

@(private = "file")
x86_comma_expr :: proc(f: ^X86, expression: CommaExpr) {
	for item in ast_list(f.c.ast, expression.exprs) {
		x86_expr(f, item)
	}
}

@(private = "file")
x86_sizeof_expr :: proc(f: ^X86, expression: SizeofExpr) {
	// sizeof of a VLA is only known while the function runs, and the declaration
	// kept it in the array's size slot.
	if symbol := f.c.ast.nodes[expression.operand].symbol; symbol != NO_SYMBOL {
		if slot, is_vla := f.vla_sizes[symbol]; is_vla {
			x86_emit(f, "movq -%d(%%rbp), %%rax", slot)
			return
		}
	}
	// An element of a variable length array is a variable length array of its own,
	// and so is a type name that holds one.
	if x86_is_vla_type(f, f.c.ast.nodes[expression.operand].type) {
		x86_type_size_expr(f, f.c.ast.nodes[expression.operand].type)
		return
	}
	x86_emit(f, "movq $%d, %%rax", type_size(&f.c.pool.types, f.c.ast.nodes[expression.operand].type))
}

@(private = "file")
x86_sizeof_type_expr :: proc(f: ^X86, expression: SizeofTypeExpr) {
	x86_type_size_expr(f, sema_type_name_type(f.c.sema, expression.type))
}

@(private = "file")
x86_alignof_expr :: proc(f: ^X86, expression: AlignofExpr) {
	type_id := sema_type_name_type(f.c.sema, expression.type)
	x86_emit(f, "movq $%d, %%rax", type_align(&f.c.pool.types, type_id))
}

x86_ident_expr :: proc(f: ^X86, node: NodeId, expression: IdentExpr) {
	symbol := f.c.ast.nodes[node].symbol
	type_id := f.c.ast.nodes[node].type
	// An enumerator is its value, not an object with a place in memory.
	if symbol != NO_SYMBOL && f.c.sema.symbols[symbol].kind == .Enumerator {
		x86_emit(f, "movq $%d, %%rax", f.c.sema.symbols[symbol].value)
		return
	}
	// A function name is its address.
	if symbol != NO_SYMBOL && f.c.sema.symbols[symbol].kind == .Function {
		x86_emit(f, "leaq %s(%%rip), %%rax", expression.name)
		return
	}
	if type_is_array(&f.c.pool.types, type_id) || x86_is_complex(&f.c.pool.types, type_id) || x86_is_long_double(&f.c.pool.types, type_id) {
		x86_ident_addr(f, node, expression)
		return
	}
	if symbol != NO_SYMBOL && symbol in f.frame {
		if x86_is_float(&f.c.pool.types, type_id) {
			x86_load_float_local(f, type_id, symbol)
			return
		}
		x86_load_local(f, type_id, symbol)
		return
	}
	if _, is_tls := f.tls[expression.name]; is_tls {
		x86_tls_address(f, expression.name)
		x86_load_typed(f, type_id)
		return
	}
	// A global object is named by its label, which is a name of its own for an
	// object declared static in a block.
	label := expression.name
	if symbol != NO_SYMBOL && f.c.sema.symbols[symbol].block_static {
		label = x86_symbol_label(f, symbol)
	}
	x86_emit(f, "leaq %s(%%rip), %%rax", label)
	x86_load_typed(f, type_id)
}

// x86_convert turns the value in %rax from one type into another: a widening or
// narrowing of an integer, and nothing at all for a pointer.
x86_convert :: proc(f: ^X86, from, to: TypeId) {
	types := &f.c.pool.types
	size := type_size(types, to)
	if type_is_pointer(types, to) || type_is_pointer(types, from) {
		return
	}
	switch size {
	case 1:
		x86_emit(f, x86_is_signed(types, to) ? "movsbq %%al, %%rax" : "movzbq %%al, %%rax")
	case 2:
		x86_emit(f, x86_is_signed(types, to) ? "movswq %%ax, %%rax" : "movzwq %%ax, %%rax")
	case 4:
		x86_emit(f, x86_is_signed(types, to) ? "movslq %%eax, %%rax" : "movl %%eax, %%eax")
	}
}

x86_unary :: proc(f: ^X86, node: NodeId, expression: UnaryExpr) {
	types := &f.c.pool.types
	#partial switch expression.op {
	case .AddressOf:
		x86_addr(f, expression.operand)
	case .Deref:
		x86_expr(f, expression.operand)
		// An array is not loaded: its value is the address of its first element, which
		// is what the pointer already holds (6.3.2.1).
		if !type_is_array(types, f.c.ast.nodes[node].type) && type_size(types, f.c.ast.nodes[node].type) > 0 {
			x86_load_typed(f, f.c.ast.nodes[node].type)
		}
	case .Plus:
		x86_expr(f, expression.operand) // a complex value keeps its address
	case .Minus:
		if x86_is_complex(types, f.c.ast.nodes[node].type) {
			x86_complex_negate(f, node, expression.operand)
			return
		}
		if x86_is_float(types, f.c.ast.nodes[node].type) {
			x86_expr(f, expression.operand)
			x86_float_negate(f, f.c.ast.nodes[node].type)
			return
		}
		x86_expr(f, expression.operand)
		x86_emit(f, "negq %%rax")
		// The negation is done in a register wider than the type, so the value is
		// brought back to its own width: "-7u" is 4294967289, not -7 (6.5.3.3).
		x86_convert(f, f.c.ast.nodes[node].type, f.c.ast.nodes[node].type)
	case .BitNot:
		x86_expr(f, expression.operand)
		x86_emit(f, "notq %%rax")
		x86_convert(f, f.c.ast.nodes[node].type, f.c.ast.nodes[node].type)
	case .LogicalNot:
		// A floating point or complex operand is not in %rax, so its truth value is
		// worked out the same way a condition is (6.5.3.3p5).
		x86_condition(f, expression.operand)
		x86_emit(f, "testq %%rax, %%rax")
		x86_emit(f, "sete %%al")
		x86_emit(f, "movzbq %%al, %%rax")
	case .PreIncrement, .PreDecrement, .PostIncrement, .PostDecrement:
		x86_inc_dec(f, node, expression)
	}
}

// x86_inc_dec writes ++ and --, which change the object and give back either
// its old value (postfix) or its new one (prefix).
x86_inc_dec :: proc(f: ^X86, node: NodeId, expression: UnaryExpr) {
	type_id := f.c.ast.nodes[node].type
	if x86_is_atomic(&f.c.pool.types, type_id) && type_is_integer(&f.c.pool.types, type_id) {
		x86_atomic_inc_dec(f, node, expression, type_id)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_inc_dec_float(f, node, expression, type_id)
		return
	}
	// A pointer steps by whole elements, anything else by one.
	step: u64 = 1
	if type_is_pointer(&f.c.pool.types, type_id) {
		step = type_size(&f.c.pool.types, x86_element_type(&f.c.pool.types, type_id))
	}
	x86_addr(f, expression.operand)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_load(f, type_id)
	postfix := expression.op == .PostIncrement || expression.op == .PostDecrement
	if postfix {
		x86_emit(f, "movq %%rax, %%rdx")
	}
	increment := expression.op == .PreIncrement || expression.op == .PostIncrement
	if increment {
		x86_emit(f, "addq $%d, %%rax", step)
	} else {
		x86_emit(f, "subq $%d, %%rax", step)
	}
	// A _Bool keeps 0 or 1 whatever the step was (6.3.1.2, 6.5.2.4).
	x86_bool_value(f, type_id)
	x86_store(f, type_id)
	if postfix {
		x86_emit(f, "movq %%rdx, %%rax")
	}
}

x86_binary :: proc(f: ^X86, node: NodeId, expression: BinaryExpr) {
	types := &f.c.pool.types
	#partial switch expression.op {
	case .LogicalAnd:
		x86_logical(f, expression, false)
		return
	case .LogicalOr:
		x86_logical(f, expression, true)
		return
	}
	left_type := f.c.ast.nodes[expression.left].type
	right_type := f.c.ast.nodes[expression.right].type
	if x86_is_complex(types, left_type) || x86_is_complex(types, right_type) {
		x86_complex_binary(f, node, expression)
		return
	}
	if x86_is_long_double(types, left_type) || x86_is_long_double(types, right_type) {
		x86_long_double_binary(f, node, expression)
		return
	}
	if x86_is_float(types, left_type) || x86_is_float(types, right_type) {
		x86_float_binary(f, node, expression)
		return
	}
	x86_expr(f, expression.left)
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.right)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	// "2 + arr" steps by whole elements just as "arr + 2" does (6.5.6): the scaling
	// multiplies the pointer, so the pointer is put in %rax whichever side it was
	// written on.
	operand_type := left_type
	if !type_is_pointer(types, left_type) && !type_is_array(types, left_type) {
		operand_type = right_type
		if expression.op == .Add {
			x86_emit(f, "xchgq %%rax, %%rcx")
		}
		if !type_is_pointer(types, right_type) && !type_is_array(types, right_type) {
			// Two numbers are combined in the type the usual arithmetic conversions
			// give them, which is what makes "-1 < 1u" false (6.3.1.8).
			operand_type = sema_usual_arithmetic(f.c.sema, left_type, right_type)
		}
	}
	x86_integer_operator(f, expression, operand_type)
}

// x86_unsigned_operand is the type a comparison is made in: an unsigned operand of
// the same rank as the other one makes the comparison unsigned (6.3.1.8).
x86_unsigned_operand :: proc(types: ^Types, operand_type, left, right: TypeId) -> TypeId {
	if !x86_is_signed(types, left) {
		return left
	}
	return right
}

// x86_integer_operator combines %rax and %rcx, the two integer operands, into
// %rax. Each family of operators has its own procedure.
x86_integer_operator :: proc(f: ^X86, expression: BinaryExpr, operand_type: TypeId) {
	unsigned := !x86_is_signed(&f.c.pool.types, operand_type)
	#partial switch expression.op {
	case .Add:
		x86_add(f, operand_type)
	case .Sub:
		x86_sub(f, expression, operand_type)
	case .Mul:
		x86_emit(f, "imulq %%rcx, %%rax")
	case .Div, .Mod:
		x86_narrow_operands(f, operand_type)
		x86_divmod(f, expression.op, unsigned)
	case .BitAnd:
		x86_emit(f, "andq %%rcx, %%rax")
	case .BitOr:
		x86_emit(f, "orq %%rcx, %%rax")
	case .BitXor:
		x86_emit(f, "xorq %%rcx, %%rax")
	case .ShiftLeft:
		x86_emit(f, "shlq %%cl, %%rax")
	case .ShiftRight:
		x86_emit(f, unsigned ? "shrq %%cl, %%rax" : "sarq %%cl, %%rax")
	case .Equal, .NotEqual, .Less, .Greater, .LessEqual, .GreaterEqual:
		x86_narrow_operands(f, operand_type)
		x86_compare(f, expression.op, unsigned)
		return
	}
	// The result of an arithmetic or bitwise operation has the type the operation
	// was made in, so a value that grew past that width is cut back to it: in
	// unsigned int, 1 - 4294967295u is 2, not -4294967294 (6.5.5). A pointer is not
	// a width: "p + n" is a pointer and "p - q" is a count of elements, and neither
	// is cut back to the size of what the pointer points at. An array of one char,
	// which is how a struct holds text that runs past its end, was cut to a byte
	// this way, so the address became a number (6.5.6).
	types := &f.c.pool.types
	pointer_result := type_is_pointer(types, operand_type) || type_is_array(types, operand_type)
	if pointer_result && expression.op == .Sub {
		right_type := f.c.ast.nodes[expression.right].type
		pointer_result = !type_is_pointer(types, right_type) && !type_is_array(types, right_type)
	}
	if !pointer_result {
		x86_convert(f, operand_type, operand_type)
	}
}

// x86_narrow_operands brings both integer operands to the width of the type they
// are combined in. Every value is held in a 64 bit register, so an unsigned int
// and a negative int look far apart there even when C says they are equal, as
// -2 and 4294967294u are (6.3.1.8).
x86_narrow_operands :: proc(f: ^X86, operand_type: TypeId) {
	if type_size(&f.c.pool.types, operand_type) >= 8 {
		return
	}
	x86_emit(f, "pushq %%rax")
	x86_emit(f, "movq %%rcx, %%rax")
	x86_convert(f, operand_type, operand_type)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	x86_convert(f, operand_type, operand_type)
}

// x86_add adds %rcx to %rax, stepping by whole elements when the left side is a
// pointer.
x86_add :: proc(f: ^X86, operand_type: TypeId) {
	// A pointer steps by whole elements, and so does an array, which has decayed to
	// the address of its first one (6.5.6).
	if type_is_pointer(&f.c.pool.types, operand_type) || type_is_array(&f.c.pool.types, operand_type) {
		x86_scale_by_type(f, x86_element_type(&f.c.pool.types, operand_type))
	}
	x86_emit(f, "addq %%rcx, %%rax")
}

// x86_sub subtracts %rcx from %rax. Two pointers give the number of elements
// between them, which is what C says a pointer subtraction means.
x86_sub :: proc(f: ^X86, expression: BinaryExpr, operand_type: TypeId) {
	types := &f.c.pool.types
	// A pointer minus an integer steps back by whole elements; a pointer minus a
	// pointer is a count of elements, which is a division (6.5.6).
	pointer := type_is_pointer(types, operand_type) || type_is_array(types, operand_type)
	// An array on either side stands for the address of its first element (6.3.2.1).
	right_type := f.c.ast.nodes[expression.right].type
	right_pointer := type_is_pointer(types, right_type) || type_is_array(types, right_type)
	if pointer && !right_pointer {
		x86_scale_by_type(f, x86_element_type(types, operand_type))
	}
	x86_emit(f, "subq %%rcx, %%rax")
	if !pointer || !right_pointer {
		return
	}
	step := type_size(types, x86_element_type(types, operand_type))
	x86_emit(f, "movq $%d, %%rcx", step)
	x86_emit(f, "cqto")
	x86_emit(f, "idivq %%rcx")
}

// x86_divmod writes a division or a remainder.
x86_divmod :: proc(f: ^X86, op: BinaryOp, unsigned: bool) {
	x86_emit(f, "movq %%rcx, %%r8")
	if unsigned {
		x86_emit(f, "xorq %%rdx, %%rdx")
		x86_emit(f, "divq %%r8")
	} else {
		x86_emit(f, "cqto")
		x86_emit(f, "idivq %%r8")
	}
	if op == .Mod {
		x86_emit(f, "movq %%rdx, %%rax")
	}
}

// x86_compare writes a comparison, leaving 1 or 0 in %rax.
x86_compare :: proc(f: ^X86, op: BinaryOp, unsigned: bool) {
	x86_emit(f, "cmpq %%rcx, %%rax")
	x86_emit(f, "%s %%al", x86_condition_code(op, unsigned))
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_condition_code is the setcc instruction a comparison uses.
x86_condition_code :: proc(op: BinaryOp, unsigned: bool) -> string {
	#partial switch op {
	case .Equal:
		return "sete"
	case .NotEqual:
		return "setne"
	case .Less:
		return unsigned ? "setb" : "setl"
	case .Greater:
		return unsigned ? "seta" : "setg"
	case .LessEqual:
		return unsigned ? "setbe" : "setle"
	case .GreaterEqual:
		return unsigned ? "setae" : "setge"
	}
	return "sete"
}

// x86_logical writes && and ||, which stop as soon as the answer is known.
x86_logical :: proc(f: ^X86, expression: BinaryExpr, is_or: bool) {
	short := codegen_label(f.c, is_or ? "or" : "and")
	end := codegen_label(f.c, is_or ? "end_or" : "end_and")
	x86_condition(f, expression.left)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, is_or ? "jnz %s" : "jz %s", short)
	x86_condition(f, expression.right)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, is_or ? "jnz %s" : "jz %s", short)
	x86_emit(f, "movq $%d, %%rax", is_or ? 0 : 1)
	x86_emit(f, "jmp %s", end)
	x86_label_line(f, short)
	x86_emit(f, "movq $%d, %%rax", is_or ? 1 : 0)
	x86_label_line(f, end)
}

x86_assign :: proc(f: ^X86, node: NodeId, expression: AssignExpr) {
	type_id := f.c.ast.nodes[node].type
	if expression.op != .Assign {
		x86_compound_assign(f, node, expression, type_id)
		return
	}
	target_type := f.c.ast.nodes[expression.target].type
	if x86_is_bit_field(f, expression.target) {
		x86_store_bit_field(f, expression.target, f.c.ast.nodes[expression.target].data.(MemberExpr), expression.value)
		return
	}
	if x86_is_record(&f.c.pool.types, target_type) {
		x86_copy_record(f, expression)
		return
	}
	if x86_is_complex(&f.c.pool.types, target_type) {
		value_type := f.c.ast.nodes[expression.value].type
		if x86_is_complex(&f.c.pool.types, value_type) &&
		   x86_complex_half(&f.c.pool.types, value_type) != x86_complex_half(&f.c.pool.types, target_type) {
			// The two kinds of complex value hold halves of different widths, so the
			// halves are converted rather than copied (6.3.1.5).
			x86_addr(f, expression.target)
			x86_emit(f, "pushq %%rax")
			x86_complex_convert(f, expression.value, expression.value, value_type, target_type)
			x86_emit(f, "movq %%rax, %%rsi")
			x86_emit(f, "popq %%rdi")
			x86_emit(f, "movq %%rdi, %%rax")
			x86_emit(f, "movq $%d, %%rcx", type_size(&f.c.pool.types, target_type))
			x86_emit(f, "rep movsb")
			return
		}
		x86_copy_complex(f, expression)
		return
	}
	if x86_is_long_double(&f.c.pool.types, target_type) {
		x86_addr(f, expression.target)
		x86_emit(f, "pushq %%rax")
		x86_long_double_operand(f, expression.value)
		x86_emit(f, "movq %%rax, %%r10")
		x86_emit(f, "popq %%rcx")
		x86_long_double_store(f)
		x86_emit(f, "movq %%rcx, %%rax")
		return
	}
	if x86_is_float(&f.c.pool.types, target_type) {
		x86_expr_as_double(f, expression.value)
		x86_addr(f, expression.target)
		x86_emit(f, "movq %%rax, %%rcx")
		x86_store_float(f, target_type)
		return
	}
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	value_type := f.c.ast.nodes[expression.value].type
	if x86_is_complex(&f.c.pool.types, value_type) {
		x86_complex_to_real(f, expression.value, type_id)
	} else {
		x86_expr(f, expression.value)
		// A floating point value assigned to an integer object is converted here,
		// since what is in the register is a double (6.5.16.1).
		if x86_is_float(&f.c.pool.types, value_type) || x86_is_long_double(&f.c.pool.types, value_type) {
			x86_float_cast(f, value_type, type_id)
		}
	}
	x86_emit(f, "popq %%rcx")
	x86_bool_value(f, target_type)
	x86_store(f, type_id)
}

// x86_bool_value turns the value in %rax into a _Bool: zero stays zero and every
// other value becomes one (6.3.1.2).
x86_bool_value :: proc(f: ^X86, type_id: TypeId) {
	if !x86_is_bool(&f.c.pool.types, type_id) {
		return
	}
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "setne %%al")
	x86_emit(f, "movzbq %%al, %%rax")
}

// x86_compound_assign writes "a += b" and its relatives: the value of the
// target is read, combined with the right side and stored back.
x86_compound_assign :: proc(f: ^X86, node: NodeId, expression: AssignExpr, type_id: TypeId) {
	if x86_is_atomic(&f.c.pool.types, type_id) && type_is_integer(&f.c.pool.types, type_id) {
		x86_atomic_compound(f, node, expression, type_id)
		return
	}
	if x86_is_complex(&f.c.pool.types, type_id) {
		x86_complex_compound(f, node, expression, type_id)
		return
	}
	// A bit-field is read with its own bits and written back with them, so the fields
	// that share its storage unit keep their own (6.5.16).
	if x86_is_bit_field(f, expression.target) {
		member := f.c.ast.nodes[expression.target].data.(MemberExpr)
		record, index, field, ok := x86_member_field(f, member, x86_member_object(f, member))
		if !ok {
			codegen_error(f.c, node, "there is no member named '%s'", member.name)
			return
		}
		bits := bit_field_layout(&f.c.pool.types, record, index)
		x86_addr(f, expression.target)
		x86_emit(f, "pushq %%rax")
		x86_load_bit_field(f, expression.target, member)
		x86_emit(f, "pushq %%rax")
		x86_expr(f, expression.value)
		x86_emit(f, "movq %%rax, %%rcx")
		x86_emit(f, "popq %%rax")
		x86_compound_apply(f, expression.op, type_id)
		x86_emit(f, "movq %%rax, %%r8")
		x86_emit(f, "popq %%rcx")
		x86_store_bits(f, field.type, bits)
		return
	}
	if x86_is_long_double(&f.c.pool.types, type_id) {
		x86_long_double_compound(f, expression, type_id)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_float_compound_assign(f, expression, type_id)
		return
	}
	// A floating point right side makes the operation a floating point one, whatever
	// the object is: "v -= 1.5" subtracts one and a half where converting 1.5 to the
	// object's type first would subtract one (6.5.16.2p3).
	right_type := f.c.ast.nodes[expression.value].type
	if x86_is_float(&f.c.pool.types, right_type) || x86_is_long_double(&f.c.pool.types, right_type) {
		x86_expr_as_double(f, expression.target)
		// The value read is kept on the stack, because working out the right side
		// uses the registers the value is in.
		x86_emit(f, "subq $8, %%rsp")
		x86_emit(f, "movsd %%xmm0, (%%rsp)")
		x86_expr_as_double(f, expression.value)
		x86_emit(f, "movapd %%xmm0, %%xmm1")
		x86_emit(f, "movsd (%%rsp), %%xmm0")
		x86_emit(f, "addq $8, %%rsp")
		#partial switch expression.op {
		case .AddAssign:
			x86_emit(f, "addsd %%xmm1, %%xmm0")
		case .SubAssign:
			x86_emit(f, "subsd %%xmm1, %%xmm0")
		case .MulAssign:
			x86_emit(f, "mulsd %%xmm1, %%xmm0")
		case .DivAssign:
			x86_emit(f, "divsd %%xmm1, %%xmm0")
		case:
			// A bitwise or shift operator has no floating point form, and the checker
			// has already reported the operand.
			x86_emit(f, "addsd %%xmm1, %%xmm0")
		}
		x86_addr(f, expression.target)
		x86_emit(f, "movq %%rax, %%rcx")
		if x86_is_bool(&f.c.pool.types, type_id) {
			x86_double_to_bool(f)
		} else {
			x86_double_to_int(f, type_id)
		}
		x86_store(f, type_id)
		return
	}
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_load(f, type_id)
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.value)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rax")
	// The operation is made in the type the two sides are promoted to, which is not
	// the object's own type when that is a _Bool: "v += 4294967295u" adds in
	// unsigned int, where 1 and 4294967295 make 0 (6.5.16.2p3, 6.3.1.8).
	arithmetic := type_id
	if type_is_integer(&f.c.pool.types, type_id) {
		arithmetic = sema_usual_arithmetic(f.c.sema, type_id, f.c.ast.nodes[expression.value].type)
	}
	x86_compound_apply(f, expression.op, arithmetic)
	if type_is_integer(&f.c.pool.types, arithmetic) {
		x86_convert(f, arithmetic, arithmetic)
	}
	// A _Bool keeps 0 or 1 whatever the operation was (6.3.1.2, 6.5.16.2).
	x86_bool_value(f, type_id)
	x86_emit(f, "popq %%rcx")
	x86_store(f, type_id)
}

// x86_compound_apply combines %rax with the right side in %rcx, for one of the
// compound assignment operators.
x86_compound_apply :: proc(f: ^X86, op: AssignOp, type_id: TypeId) {
	types := &f.c.pool.types
	// "p += 2" steps by whole elements, the way "p + 2" does (6.5.14, 6.5.6).
	if (op == .AddAssign || op == .SubAssign) &&
	   (type_is_pointer(types, type_id) || type_is_array(types, type_id)) {
		x86_scale_by_type(f, x86_element_type(types, type_id))
	}
	if opcode := x86_compound_opcode(op); opcode != "" {
		x86_emit(f, "%s %%rcx, %%rax", opcode)
		return
	}
	unsigned := !x86_is_signed(&f.c.pool.types, type_id)
	#partial switch op {
	case .DivAssign, .ModAssign:
		x86_compound_divide(f, op, unsigned)
	case .ShiftLeftAssign:
		x86_emit(f, "shlq %%cl, %%rax")
	case .ShiftRightAssign:
		x86_emit(f, unsigned ? "shrq %%cl, %%rax" : "sarq %%cl, %%rax")
	}
}

// x86_compound_opcode names the instruction of the compound assignments that
// have no special case, or "" for the others.
@(private = "file")
x86_compound_opcode :: proc(op: AssignOp) -> string {
	#partial switch op {
	case .AddAssign:
		return "addq"
	case .SubAssign:
		return "subq"
	case .MulAssign:
		return "imulq"
	case .BitAndAssign:
		return "andq"
	case .BitOrAssign:
		return "orq"
	case .BitXorAssign:
		return "xorq"
	}
	return ""
}

@(private = "file")
x86_compound_divide :: proc(f: ^X86, op: AssignOp, unsigned: bool) {
	x86_emit(f, "movq %%rcx, %%r8")
	if unsigned {
		x86_emit(f, "xorq %%rdx, %%rdx")
		x86_emit(f, "divq %%r8")
	} else {
		x86_emit(f, "cqto")
		x86_emit(f, "idivq %%r8")
	}
	if op == .ModAssign {
		x86_emit(f, "movq %%rdx, %%rax")
	}
}

x86_cond :: proc(f: ^X86, node: NodeId, expression: CondExpr) {
	else_label := codegen_label(f.c, "cond_else")
	end := codegen_label(f.c, "cond_end")
	// The value of a conditional whose sides are aggregates is the object the chosen
	// side names, so the address of it is what is left in %rax (6.5.15). A complex
	// value travels as an address too, but the side may still have to be converted
	// to the width of the conditional, which x86_cond_side does.
	result_type := f.c.ast.nodes[node].type
	aggregate := x86_by_value_size(f, result_type) > 0 && !x86_is_complex(&f.c.pool.types, result_type)
	x86_condition(f, expression.cond)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz %s", else_label)
	if aggregate {
		x86_addr(f, expression.then_expr)
	} else {
		x86_cond_side(f, node, expression.then_expr)
	}
	x86_emit(f, "jmp %s", end)
	x86_label_line(f, else_label)
	if aggregate {
		x86_addr(f, expression.else_expr)
	} else {
		x86_cond_side(f, node, expression.else_expr)
	}
	x86_label_line(f, end)
}

// x86_cond_side writes one side of a conditional, converted to the type of the
// conditional: the two sides are brought to one type, and that type is what the
// whole expression has, so a char side and a float side are both left as the float
// they became (6.5.15p5).
x86_cond_side :: proc(f: ^X86, node: NodeId, side: NodeId) {
	types := &f.c.pool.types
	side_type := f.c.ast.nodes[side].type
	result := f.c.ast.nodes[node].type
	if side_type != TYPE_NONE && result != TYPE_NONE && !type_same_unqualified(types, side_type, result) {
		x86_cast(f, side, side, side_type, result)
		return
	}
	x86_expr(f, side)
}

// x86_call writes a call: the arguments that go on the stack are written into
// the area the ABI lays them out in, and the ones that fit in a register are
// pushed right to left and popped into it. A call that returns an aggregate
// leaves the address of its result in %rax, from a slot the frame set aside.
x86_call :: proc(f: ^X86, node: NodeId, expression: CallExpr) {
	if x86_fence_call(f, expression) {
		return
	}
	args := ast_list(f.c.ast, expression.args)
	result := x86_by_value_size(f, f.c.ast.nodes[node].type)
	// A big aggregate comes back in an object the caller names, so the address of
	// the slot is the first integer argument and the others move up one register.
	hidden := result > 0 && !x86_aggregate_in_registers(result)
	first_integer := hidden ? 1 : 0
	placements := x86_call_placements(f, args, first_integer)
	offsets, total := x86_call_layout(f, args, placements)
	// What is being called is worked out before the arguments are placed when it is an
	// expression of its own: working it out may be a call, which would write over the
	// registers the arguments are put in (6.5.2.2).
	if _, indirect := x86_call_label(f, expression.callee); indirect {
		x86_expr(f, expression.callee)
		x86_emit(f, "movq %%rax, -%d(%%rbp)", int(f.stack_slots[node]) - 8)
	}
	// The stack pointer is kept in the frame and put back after the call, and the
	// area is taken from a sixteen byte boundary below it. The ABI wants the stack
	// aligned at the call whatever the area holds, and an operand of an expression
	// above this one may have left its own value pushed.
	x86_emit(f, "movq %%rsp, -%d(%%rbp)", f.stack_slots[node])
	x86_emit(f, "subq $%d, %%rsp", total + 16)
	x86_emit(f, "andq $-16, %%rsp")
	for arg, index in args {
		if !placements[index].in_registers {
			x86_place_argument(f, arg, offsets[index])
		}
	}
	// The arguments that go in registers are pushed in reverse, since they are
	// popped off in order.
	for index := len(args); index > 0; index -= 1 {
		if placements[index - 1].in_registers {
			x86_push_argument(f, args[index - 1])
		}
	}
	if hidden {
		x86_emit(f, "leaq -%d(%%rbp), %%rax", f.temp_slots[node])
		x86_emit(f, "pushq %%rax")
	}
	floats_used := x86_load_arguments(f, args, placements, first_integer)
	// A variadic callee is told how many vector registers carried arguments, so that
	// it knows whether it has to save them; the count goes in %al (3.5.7). An
	// indirect call takes its target in %r11 here, since %al is part of %rax.
	target, indirect := x86_call_label(f, expression.callee)
	if indirect {
		x86_emit(f, "movq -%d(%%rbp), %%rax", int(f.stack_slots[node]) - 8)
		target = "*%rax"
	}
	if x86_call_is_variadic(f, expression.callee) {
		if target == "*%rax" {
			x86_emit(f, "movq %%rax, %%r11")
			target = "*%r11"
		}
		x86_emit(f, "movb $%d, %%al", min(floats_used, len(X86_FLOAT_ARG_REGS)))
	}
	x86_emit(f, "call %s", target)
	x86_emit(f, "movq -%d(%%rbp), %%rsp", f.stack_slots[node])
	x86_call_result(f, node, result)
	if result == 0 {
		x86_call_float_result(f, node)
	}
}

// x86_call_float_result widens a float that a call handed back in the low half of
// %xmm0 to the double the expression model keeps, which is what every read of the
// value expects (3.2.3).
@(private = "file")
x86_call_float_result :: proc(f: ^X86, node: NodeId) {
	types := &f.c.pool.types
	type_id := f.c.ast.nodes[node].type
	if type_id == TYPE_NONE || !x86_is_float(types, type_id) {
		return
	}
	if type_size(types, type_id) == 4 {
		x86_emit(f, "cvtss2sd %%xmm0, %%xmm0")
	}
}

// x86_call_is_variadic says whether the function a call names takes more arguments
// than its parameter list says.
@(private = "file")
x86_call_is_variadic :: proc(f: ^X86, callee: NodeId) -> bool {
	types := &f.c.pool.types
	inner := f.c.ast.nodes[callee].type
	if inner == TYPE_NONE {
		return false
	}
	#partial switch data in types_get(types, type_decay(types, inner)).data {
	case FunctionType:
		return data.is_variadic
	}
	return false
}

// x86_call_layout works out where the arguments that go on the stack sit,
// measured from the stack pointer at the call, and how many bytes the area takes.
// Each argument starts on its own alignment, sixteen bytes for a long double and
// eight for everything else (3.5.7), so the place of one follows from the sizes
// of the ones before it rather than from the order pushes would fall in.
x86_call_layout :: proc(f: ^X86, args: []NodeId, placements: []X86ArgumentPlacement) -> (offsets: []int, total: int) {
	offsets = make([]int, len(args), context.temp_allocator)
	for arg, index in args {
		if placements[index].in_registers {
			continue
		}
		size, alignment := x86_stack_argument_size(f, f.c.ast.nodes[arg].type)
		total = int(align_up(u64(total), u64(alignment)))
		offsets[index] = total
		total += size
	}
	return offsets, int(align_up(u64(total), 16))
}

// x86_stack_argument_size is how many bytes an argument takes in the stack area
// of a call, and the alignment it starts on.
x86_stack_argument_size :: proc(f: ^X86, type_id: TypeId) -> (size: int, alignment: int) {
	if x86_is_long_double(&f.c.pool.types, type_id) {
		return 16, 16
	}
	if size := x86_by_value_size(f, type_id); size > 0 {
		return int(align_up(u64(size), 8)), 8
	}
	return 8, 8
}

// x86_place_argument writes one argument into its place in the stack area of a
// call, at a distance from the stack pointer.
x86_place_argument :: proc(f: ^X86, arg: NodeId, offset: int) {
	type_id := f.c.ast.nodes[arg].type
	if x86_is_long_double(&f.c.pool.types, type_id) {
		x86_expr(f, arg)
		x86_emit(f, "movq (%%rax), %%rcx")
		x86_emit(f, "movq %%rcx, %d(%%rsp)", offset)
		x86_emit(f, "movq 8(%%rax), %%rcx")
		x86_emit(f, "movq %%rcx, %d(%%rsp)", offset + 8)
		return
	}
	if size := x86_by_value_size(f, type_id); size > 0 {
		// A complex value is already the address of what it holds, where a record
		// has to be taken the address of, unless it is the value of an assignment, a
		// conditional or a call, which is an address already (6.5.16p3).
		already_address := false
		#partial switch _ in f.c.ast.nodes[arg].data {
		case AssignExpr, CondExpr, CallExpr, CommaExpr:
			already_address = true
		}
		if already_address || x86_is_complex(&f.c.pool.types, type_id) {
			x86_expr(f, arg)
		} else {
			x86_addr(f, arg)
		}
		x86_copy_to_stack(f, size, offset)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_expr_as_double(f, arg)
		x86_emit(f, "movsd %%xmm0, %d(%%rsp)", offset)
		return
	}
	x86_expr(f, arg)
	x86_emit(f, "movq %%rax, %d(%%rsp)", offset)
}

// x86_copy_to_stack copies size bytes from the address in %rax into the stack
// area of a call, at a distance from the stack pointer.
x86_copy_to_stack :: proc(f: ^X86, size, offset: int) {
	x86_emit(f, "movq %%rax, %%r10")
	at := offset
	for size - (at - offset) >= 8 {
		x86_emit(f, "movq %d(%%r10), %%r11", at - offset)
		x86_emit(f, "movq %%r11, %d(%%rsp)", at)
		at += 8
	}
	for size - (at - offset) >= 4 {
		x86_emit(f, "movl %d(%%r10), %%r11d", at - offset)
		x86_emit(f, "movl %%r11d, %d(%%rsp)", at)
		at += 4
	}
	for size - (at - offset) >= 2 {
		x86_emit(f, "movw %d(%%r10), %%r11w", at - offset)
		x86_emit(f, "movw %%r11w, %d(%%rsp)", at)
		at += 2
	}
	if size - (at - offset) == 1 {
		x86_emit(f, "movb (%%r10), %%r11b")
		x86_emit(f, "movb %%r11b, %d(%%rsp)", at)
	}
}

// x86_call_result leaves the address of an aggregate that a call handed back in
// %rax. A result that came in %rax and %rdx is first put in its slot, so that
// the rest of the expression can treat it like any other object.
@(private = "file")
// x86_fence_call writes the fences this compiler provides itself. A thread fence
// is an mfence, which orders every load and store of the thread; a signal fence
// only keeps the compiler from moving anything across it, and since each statement
// here is generated in order there is nothing to emit for it.
x86_fence_call :: proc(f: ^X86, expression: CallExpr) -> bool {
	data, is_name := f.c.ast.nodes[expression.callee].data.(IdentExpr)
	if !is_name {
		return false
	}
	name := data.name
	if name == "__atomic_thread_fence" {
		x86_emit(f, "mfence")
	} else if name != "__atomic_signal_fence" {
		return false
	}
	x86_emit(f, "xorq %%rax, %%rax")
	return true
}

x86_call_result :: proc(f: ^X86, node: NodeId, size: int) {
	if size == 0 {
		return
	}
	slot := f.temp_slots[node]
	// A long double comes back on the x87 stack, so it goes into the slot from st(0)
	// rather than from a register (3.2.3).
	if x86_is_long_double(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
		x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
		return
	}
	// An aggregate that holds nothing but a long double comes back on the x87 stack
	// as well, and the bytes the value does not cover are left at zero (3.2.3).
	if x86_x87_aggregate(f, f.c.ast.nodes[node].type) {
		x86_emit(f, "fstpt -%d(%%rbp)", slot)
		for k in 10 ..< size {
			x86_emit(f, "movb $0, -%d(%%rbp)", int(slot) - k)
		}
		x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
		return
	}
	if !x86_aggregate_in_registers(size) {
		x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
		return
	}
	// Each eightbyte came back in the register of its own class, so it goes into the
	// slot from there (3.2.3).
	floating: [2]bool
	count := va_arg_eightbytes(&f.c.pool.types, f.c.ast.nodes[node].type, &floating)
	integers, sse := 0, 0
	for k in 0 ..< max(count, 0) {
		if floating[k] {
			x86_emit(f, "movq %s, -%d(%%rbp)", X86_FLOAT_ARG_REGS[sse], int(slot) - k * 8)
			sse += 1
			continue
		}
		x86_emit(f, "movq %s, -%d(%%rbp)", X86_RESULT_REGS[integers], int(slot) - k * 8)
		integers += 1
	}
	x86_emit(f, "leaq -%d(%%rbp), %%rax", slot)
}

// x86_push_argument puts one argument on the stack for a call.
@(private = "file")
x86_push_argument :: proc(f: ^X86, arg: NodeId) {
	// An array or a function decays to a pointer to its first element, so what
	// travels is its address, not the value the expression would load (6.3.2.1).
	node_type := f.c.ast.nodes[arg].type
	if type_is_array(&f.c.pool.types, node_type) || type_is_function(&f.c.pool.types, node_type) {
		x86_addr(f, arg)
		x86_emit(f, "pushq %%rax")
		return
	}
	type_id := type_decay(&f.c.pool.types, node_type)
	if x86_is_long_double(&f.c.pool.types, type_id) {
		// Sixteen bytes on the stack, which is where the ABI puts a long double.
		x86_expr(f, arg)
		x86_emit(f, "subq $16, %%rsp")
		x86_emit(f, "movq (%%rax), %%rcx")
		x86_emit(f, "movq %%rcx, (%%rsp)")
		x86_emit(f, "movq 8(%%rax), %%rcx")
		x86_emit(f, "movq %%rcx, 8(%%rsp)")
		return
	}
	if size := x86_by_value_size(f, type_id); size > 0 {
		x86_push_by_value(f, arg, size)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		x86_expr_as_double(f, arg)
		x86_push_double(f)
		return
	}
	x86_expr(f, arg)
	x86_emit(f, "pushq %%rax")
}

// x86_push_by_value pushes the eightbytes of an aggregate that the ABI passes in
// registers, the high one first, since the registers are filled by popping. An
// aggregate too big for registers goes into the stack area instead, so this only
// ever sees the ones that fit.
@(private = "file")
x86_push_by_value :: proc(f: ^X86, node: NodeId, size: int) {
	// A long double and a complex value are already the address of what they hold,
	// and so is the value of an assignment, a conditional or a call that hands back
	// an aggregate: only an object has an address to take (6.5.16p3).
	node_type := f.c.ast.nodes[node].type
	already_address := false
	#partial switch _ in f.c.ast.nodes[node].data {
	case AssignExpr, CondExpr, CallExpr, CommaExpr:
		already_address = true
	}
	if already_address ||
	   x86_is_long_double(&f.c.pool.types, node_type) ||
	   x86_is_complex(&f.c.pool.types, node_type) {
		x86_expr(f, node)
	} else {
		x86_addr(f, node)
	}
	count, _ := x86_by_value_registers(size)
	for i := count - 1; i >= 0; i -= 1 {
		x86_emit(f, "pushq %d(%%rax)", i * 8)
	}
}

// X86ArgumentPlacement is where one argument of a call goes: in the registers of
// its class, taking so many of each, or in the area on the stack.
X86ArgumentPlacement :: struct {
	in_registers: bool,
	integers:     int,
	floats:       int,
}

// x86_call_placements decides where each argument of a call goes. The integer and
// the floating point registers are counted apart, and every argument is decided on
// its own: one that does not fit in the registers of its class goes into the area on
// the stack while a later one of the other class still goes in a register, which is
// what the ABI says (3.2.3, 3.5.7) and what gcc does.
x86_call_placements :: proc(f: ^X86, args: []NodeId, first_integer: int) -> []X86ArgumentPlacement {
	types := &f.c.pool.types
	placements := make([]X86ArgumentPlacement, len(args), context.temp_allocator)
	integers := first_integer
	floats := 0
	for arg, index in args {
		type_id := type_decay(types, f.c.ast.nodes[arg].type)
		// A long double is an X87 class argument, which the ABI hands over on the
		// stack (3.5.7).
		if x86_is_long_double(types, type_id) {
			continue
		}
		if size := x86_by_value_size(f, type_id); size > 0 {
			// An aggregate takes a register of its own class for each of its
			// eightbytes, and none at all when one of them does not fit.
			floating: [2]bool
			count := va_arg_eightbytes(types, type_id, &floating)
			sse := 0
			for k in 0 ..< max(count, 0) {
				if floating[k] {
					sse += 1
				}
			}
			if count < 0 || integers + count - sse > len(X86_ARG_REGS) || floats + sse > len(X86_FLOAT_ARG_REGS) {
				continue
			}
			placements[index] = X86ArgumentPlacement{in_registers = true, integers = count - sse, floats = sse}
			integers += count - sse
			floats += sse
			continue
		}
		if x86_is_float(types, type_id) {
			if floats < len(X86_FLOAT_ARG_REGS) {
				placements[index] = X86ArgumentPlacement{in_registers = true, floats = 1}
				floats += 1
			}
			continue
		}
		if integers < len(X86_ARG_REGS) {
			placements[index] = X86ArgumentPlacement{in_registers = true, integers = 1}
			integers += 1
		}
	}
	return placements
}

// x86_load_arguments pops the arguments that fit in registers, in order, into
// the registers of their class. first_integer is 1 when the hidden pointer of a
// big aggregate result took %rdi.
x86_load_arguments :: proc(f: ^X86, args: []NodeId, placements: []X86ArgumentPlacement, first_integer: int) -> (floats_used: int) {
	types := &f.c.pool.types
	integers := first_integer
	floats := 0
	if first_integer == 1 {
		x86_emit(f, "popq %%rdi")
	}
	for arg, index in args {
		if !placements[index].in_registers {
			continue
		}
		type_id := type_decay(types, f.c.ast.nodes[arg].type)
		if size := x86_by_value_size(f, type_id); size > 0 {
			// Each eightbyte goes into the next register of its own class, and they
			// were pushed in reverse, so they come off the stack in order (3.5.7).
			floating: [2]bool
			eightbytes := va_arg_eightbytes(types, type_id, &floating)
			for k in 0 ..< eightbytes {
				if floating[k] {
					x86_emit(f, "movsd (%%rsp), %s", X86_FLOAT_ARG_REGS[floats])
					x86_emit(f, "addq $8, %%rsp")
					floats += 1
					continue
				}
				x86_emit(f, "popq %s", X86_ARG_REGS[integers])
				integers += 1
			}
			continue
		}
		if x86_is_float(types, type_id) {
			// A float travels in the low half of the register, so the value the
			// expression left as a double is rounded to the parameter's type before
			// it goes in (3.2.3).
			x86_emit(f, "movsd (%%rsp), %s", X86_FLOAT_ARG_REGS[floats])
			if type_size(types, type_id) == 4 {
				x86_emit(f, "cvtsd2ss %s, %s", X86_FLOAT_ARG_REGS[floats], X86_FLOAT_ARG_REGS[floats])
			}
			x86_emit(f, "addq $8, %%rsp")
			floats += 1
			continue
		}
		x86_emit(f, "popq %s", X86_ARG_REGS[integers])
		integers += 1
	}
	return floats
}



// x86_call_target names the thing a call goes to: a function by name, or the
// value of a function pointer, which is loaded into %rax first. The arguments are
// already in their registers by then, so %rax is free to hold the target.
@(private = "file")
x86_call_label :: proc(f: ^X86, callee: NodeId) -> (label: string, indirect: bool) {
	inner := callee
	for {
		#partial switch data in f.c.ast.nodes[inner].data {
		case ParenExpr:
			inner = data.inner
			continue
		case IdentExpr:
			if x86_names_function(f, inner) {
				return data.name, false
			}
		}
		break
	}
	return "", true
}

// x86_names_function reports whether an identifier names a function rather than
// an object, which decides between a direct and an indirect call.
@(private = "file")
x86_names_function :: proc(f: ^X86, node: NodeId) -> bool {
	symbol := f.c.ast.nodes[node].symbol
	return symbol != NO_SYMBOL && f.c.sema.symbols[symbol].kind == .Function
}

// x86_callee_name is the symbol a call goes to. Only direct calls to a named
// function are supported for now.
x86_callee_name :: proc(f: ^X86, callee: NodeId) -> string {
	inner := callee
	for {
		#partial switch data in f.c.ast.nodes[inner].data {
		case ParenExpr:
			inner = data.inner
			continue
		case IdentExpr:
			return data.name
		}
		break
	}
	codegen_error(f.c, callee, "only a call to a named function is supported by this backend yet")
	return "main"
}

// ---------------------------------------------------------------------------
// Initializers
// ---------------------------------------------------------------------------

// x86_initializer stores the initializer of a local object in its slot. A
// braced initializer fills the object member by member.
x86_initializer :: proc(f: ^X86, init: NodeId, type_id: TypeId, symbol: SymbolId) {
	if literal, is_literal := f.c.ast.nodes[init].data.(StringLiteral); is_literal && x86_is_char_array(f, type_id) {
		x86_init_string(f, literal, type_id, symbol)
		return
	}
	init_list, is_list := f.c.ast.nodes[init].data.(InitList)
	if is_list {
		// A list that holds one string literal fills an array of char, as the
		// literal alone does (6.7.8p14).
		if literal, is_string := x86_braced_string(f, init_list); is_string && x86_is_char_array(f, type_id) {
			x86_init_string(f, literal, type_id, symbol)
			return
		}
		x86_init_object_list(f, init_list, type_id, symbol)
		return
	}
	// A complex object starting from a complex value of another kind has its halves
	// converted rather than copied, which is what an assignment of the two does
	// (6.3.1.5).
	if x86_is_complex(&f.c.pool.types, type_id) {
		value_type := f.c.ast.nodes[init].type
		if x86_is_complex(&f.c.pool.types, value_type) &&
		   x86_complex_half(&f.c.pool.types, value_type) != x86_complex_half(&f.c.pool.types, type_id) {
			x86_local_address(f, symbol, "%rdi")
			x86_emit(f, "pushq %%rdi")
			x86_complex_convert(f, init, init, value_type, type_id)
			x86_emit(f, "movq %%rax, %%rsi")
			x86_emit(f, "popq %%rdi")
			x86_emit(f, "movq %%rdi, %%rax")
			x86_emit(f, "movq $%d, %%rcx", type_size(&f.c.pool.types, type_id))
			x86_emit(f, "rep movsb")
			return
		}
	}
	if x86_by_value_size(f, type_id) > 0 {
		x86_init_object_copy(f, init, type_id, symbol)
		return
	}
	x86_init_scalar_local(f, init, type_id, symbol)
}

// x86_init_object_list fills the object from a list: the address of the object
// first, then each value at its place in it.
@(private = "file")
x86_init_object_list :: proc(f: ^X86, init_list: InitList, type_id: TypeId, symbol: SymbolId) {
	x86_local_address(f, symbol, "%rax")
	x86_emit(f, "pushq %%rax")
	// The members the list does not name are zero (6.7.8p21).
	x86_zero_address(f, int(type_size(&f.c.pool.types, type_id)))
	x86_init_list(f, init_list, type_id, 0)
	x86_emit(f, "popq %%rax")
}

// x86_init_object_copy copies an aggregate over the object: the initializer is
// another object of the same shape, so its bytes are copied rather than a value
// loaded. A call leaves the address of its result in %rax, which is the same thing
// as the address of a variable here.
@(private = "file")
x86_init_object_copy :: proc(f: ^X86, init: NodeId, type_id: TypeId, symbol: SymbolId) {
	size := x86_by_value_size(f, type_id)
	x86_init_object_address(f, init, type_id)
	x86_emit(f, "movq %%rax, %%r10")
	x86_local_address(f, symbol, "%r11")
	x86_copy_bytes(f, size)
}

// x86_init_object_address leaves in %rax the address of the object an aggregate
// initializer stands for: a long double and a complex value are objects of their
// own, and so is anything else that is not already one.
@(private = "file")
x86_init_object_address :: proc(f: ^X86, init: NodeId, type_id: TypeId) {
	types := &f.c.pool.types
	if x86_is_long_double(types, type_id) {
		x86_long_double_operand(f, init)
		return
	}
	if x86_is_complex(types, type_id) {
		// A real number initializing a complex object gives its real part and leaves
		// the imaginary part zero (6.7.8p11); only a complex value is an object
		// whose address is the value.
		if x86_is_complex(types, f.c.ast.nodes[init].type) {
			x86_expr(f, init)
		} else {
			x86_complex_from_real(f, init, init, type_id)
		}
		return
	}
	x86_addr(f, init)
}

// x86_init_scalar_local stores a value in the slot of a local whose type is a
// number, converting it to that type first.
@(private = "file")
x86_init_scalar_local :: proc(f: ^X86, init: NodeId, type_id: TypeId, symbol: SymbolId) {
	types := &f.c.pool.types
	if x86_is_float(types, type_id) {
		x86_expr_as_double(f, init)
		x86_store_float_local(f, type_id, symbol)
		return
	}
	if x86_is_float(types, f.c.ast.nodes[init].type) {
		// A floating point value converted to an integer truncates toward zero, and
		// one converted to a _Bool compares with zero (6.3.1.2).
		x86_expr_as_double(f, init)
		if x86_is_bool(types, type_id) {
			x86_double_to_bool(f)
		} else {
			x86_double_to_int(f, type_id)
		}
		x86_store_local(f, type_id, symbol)
		return
	}
	x86_expr(f, init)
	x86_bool_value(f, type_id)
	x86_store_local(f, type_id, symbol)
}

// x86_braced_string is the string literal of a list that holds one.
x86_braced_string :: proc(f: ^X86, init: InitList) -> (literal: StringLiteral, ok: bool) {
	items := ast_list(f.c.ast, init.items)
	if len(items) != 1 {
		return {}, false
	}
	return f.c.ast.nodes[f.c.ast.nodes[items[0]].data.(InitItem).value].data.(StringLiteral)
}

// x86_is_char_array says whether a type is an array whose elements are one byte
// wide, which is what a string literal can fill.
x86_is_char_array :: proc(f: ^X86, type_id: TypeId) -> bool {
	types := &f.c.pool.types
	array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
	return is_array && type_size(types, array.element) == 1
}

// x86_init_string fills an array of char with a string literal: the characters,
// the null that ends them when the array has room, and zeros after that.
x86_init_string :: proc(f: ^X86, literal: StringLiteral, type_id: TypeId, symbol: SymbolId) {
	size := int(type_size(&f.c.pool.types, type_id))
	label := codegen_string_label(f.c, literal.value)
	copied := min(size, len(literal.value) + 1)
	x86_emit(f, "leaq %s(%%rip), %%r10", label)
	x86_local_address(f, symbol, "%r11")
	x86_copy_bytes(f, copied)
	if rest := size - copied; rest > 0 {
		x86_emit(f, "leaq %d(%%r11), %%rdi", copied)
		x86_emit(f, "xorl %%eax, %%eax")
		x86_emit(f, "movq $%d, %%rcx", rest)
		x86_emit(f, "rep stosb")
	}
}

// x86_init_list fills an object from a list: each item goes to the place the walk
// has reached, which follows the designators and the members in order (6.7.8). The
// object is at offset from the frame pointer, and so is every place in it.
// x86_zero_address writes zeroes over an object whose address is in %rax, which is
// where the members a partial initializer does not name get their value (6.7.8p21).
// The address is left where it was.
@(private = "file")
x86_zero_address :: proc(f: ^X86, size: int) {
	if size <= 0 {
		return
	}
	x86_emit(f, "movq (%%rsp), %%rdi")
	x86_emit(f, "movq $%d, %%rcx", size)
	x86_emit(f, "xorl %%eax, %%eax")
	x86_emit(f, "rep stosb")
}

x86_init_list :: proc(f: ^X86, init: InitList, type_id: TypeId, offset: u64) {
	w := InitWalk{ast = f.c.ast, pool = f.c.pool, sema = f.c.sema}
	// A list that holds one string literal fills an array of char, as the literal
	// alone does (6.7.8p14).
	if value, is_string := init_braced_string(w, init); is_string && init_is_char_array(w, type_id) {
		x86_init_item(f, value, type_id, offset)
		return
	}
	cursor := init_cursor_start(w, type_id)
	for item in ast_list(f.c.ast, init.items) {
		item_data := f.c.ast.nodes[item].data.(InitItem)
		if len(ast_list(f.c.ast, item_data.designators)) > 0 {
			if !init_cursor_designate(w, type_id, item_data.designators, &cursor) {
				continue
			}
		}
		if cursor.done {
			return
		}
		place, at := init_cursor_place(w, type_id, cursor)
		// Braces left out of a nested aggregate: the value fills its first leaf,
		// and the items after it fill the rest (6.7.8p20).
		if !init_item_whole(w, item_data.value, place) {
			init_cursor_descend(w, type_id, &cursor)
			place, at = init_cursor_place(w, type_id, cursor)
		}
		if bits, field_type, is_bit_field := init_cursor_bit_field(w, type_id, cursor); is_bit_field {
			x86_init_bit_field(f, item_data.value, field_type, offset + at, bits)
		} else {
			x86_init_item(f, item_data.value, place, offset + at)
		}
		init_cursor_advance(w, type_id, &cursor)
	}
}

// x86_init_bit_field writes one bit-field of an object being initialized: the
// storage unit is read, the field's bits are replaced, and the unit is written
// back, so the fields that share it keep their own bits (6.7.2.1).
@(private = "file")
x86_init_bit_field :: proc(f: ^X86, value: NodeId, field_type: TypeId, offset: u64, bits: BitField) {
	unit_size := type_size(&f.c.pool.types, field_type)
	x86_emit(f, "movq (%%rsp), %%rax")
	if offset > 0 {
		x86_emit(f, "addq $%d, %%rax", i64(offset))
	}
	x86_emit(f, "pushq %%rax")
	x86_expr(f, value)
	x86_emit(f, "movq %%rax, %%r8")
	x86_emit(f, "popq %%rcx")
	x86_load_unit(f, unit_size)
	field_mask := bit_field_mask(bits.width) << bits.bit_offset
	x86_and_immediate(f, ~field_mask)
	x86_emit(f, "movq %%r8, %%r9")
	if bits.bit_offset > 0 {
		x86_emit(f, "shlq $%d, %%r9", bits.bit_offset)
	}
	x86_and_immediate_r9(f, field_mask)
	x86_emit(f, "orq %%r9, %%rax")
	x86_store_unit(f, unit_size)
}

// x86_init_has_designators says whether any item of a list carries a designator.
x86_init_has_designators :: proc(f: ^X86, init: InitList) -> bool {
	for item in ast_list(f.c.ast, init.items) {
		if len(ast_list(f.c.ast, f.c.ast.nodes[item].data.(InitItem).designators)) > 0 {
			return true
		}
	}
	return false
}

// x86_init_aggregate fills an aggregate from a list, taking as many items as it
// needs and leaving the cursor after the last one it used. Braces left out of a
// nested aggregate are handled here: an item that is not a list fills the first
// scalar the nested aggregate needs, and the items after it fill the rest
// (6.7.8p20).
x86_init_aggregate :: proc(f: ^X86, type_id: TypeId, init: InitList, offset: u64, cursor: ^int) {
	types := &f.c.pool.types
	items := ast_list(f.c.ast, init.items)
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		count := data.count
		if data.kind != .Fixed {
			count = u64(len(items))
		}
		element_size := type_size(types, data.element)
		for index in u64(0) ..< count {
			if cursor^ >= len(items) {
				return
			}
			x86_init_element(f, data.element, init, offset + index * element_size, cursor)
		}
	case RecordType:
		for field, index in types_fields(types, data) {
			if cursor^ >= len(items) {
				return
			}
			x86_init_element(f, field.type, init, offset + field_offset(types, data, index), cursor)
		}
	case:
		// A scalar in braces: int x = {1};
		if cursor^ < len(items) {
			x86_init_item(f, f.c.ast.nodes[items[cursor^]].data.(InitItem).value, type_id, offset)
			cursor^ += 1
		}
	}
}

// x86_init_element fills one element of an aggregate: one item for a scalar, and as
// many as it needs for a nested aggregate whose braces were left out.
x86_init_element :: proc(f: ^X86, type_id: TypeId, init: InitList, offset: u64, cursor: ^int) {
	items := ast_list(f.c.ast, init.items)
	value := f.c.ast.nodes[items[cursor^]].data.(InitItem).value
	if _, is_list := f.c.ast.nodes[value].data.(InitList); is_list {
		x86_init_item(f, value, type_id, offset)
		cursor^ += 1
		return
	}
	// A string literal fills an array of char whole, even with the braces left off
	// (6.7.8p14, p20).
	if _, is_string := f.c.ast.nodes[value].data.(StringLiteral); is_string && x86_is_char_array(f, type_id) {
		x86_init_item(f, value, type_id, offset)
		cursor^ += 1
		return
	}
	if x86_is_aggregate(f, type_id) {
		x86_init_aggregate(f, type_id, init, offset, cursor)
		return
	}
	x86_init_item(f, value, type_id, offset)
	cursor^ += 1
}

// x86_is_aggregate says whether a type is an array or a record.
x86_is_aggregate :: proc(f: ^X86, type_id: TypeId) -> bool {
	types := &f.c.pool.types
	#partial switch _ in types_get(types, type_strip_atomic(types, type_id)).data {
	case ArrayType, RecordType:
		return true
	}
	return false
}

// x86_init_item writes one value of an initializer at a place in the object
// whose address is on the stack.
x86_init_item :: proc(f: ^X86, value: NodeId, type_id: TypeId, offset: u64) {
	if _, is_list := f.c.ast.nodes[value].data.(InitList); is_list {
		x86_init_list(f, f.c.ast.nodes[value].data.(InitList), type_id, offset)
		return
	}
	// A string literal fills an array of char with its characters, wherever the
	// array stands in the object (6.7.8p14).
	if literal, is_string := f.c.ast.nodes[value].data.(StringLiteral); is_string && x86_is_char_array(f, type_id) {
		size := int(type_size(&f.c.pool.types, type_id))
		copied := min(size, len(literal.value) + 1)
		x86_emit(f, "movq (%%rsp), %%r11")
		if offset > 0 {
			x86_emit(f, "addq $%d, %%r11", offset)
		}
		x86_emit(f, "leaq %s(%%rip), %%r10", codegen_string_label(f.c, literal.value))
		x86_copy_bytes(f, copied)
		if rest := size - copied; rest > 0 {
			x86_emit(f, "leaq %d(%%r11), %%rdi", copied)
			x86_emit(f, "xorl %%eax, %%eax")
			x86_emit(f, "movq $%d, %%rcx", rest)
			x86_emit(f, "rep stosb")
		}
		return
	}
	// A long double and a complex value are objects of their own, even as members,
	// so their bytes are copied into the place: writing a double there would lose
	// the bits that do not fit in one (6.7.8p13).
	if x86_by_value_size(f, type_id) > 0 {
		x86_init_object_address(f, value, type_id)
		x86_emit(f, "movq %%rax, %%r10")
		x86_emit(f, "movq (%%rsp), %%r11")
		if offset > 0 {
			x86_emit(f, "addq $%d, %%r11", i64(offset))
		}
		x86_copy_bytes(f, int(type_size(&f.c.pool.types, type_id)))
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		// A floating point member is written from %xmm0, not from %rax.
		x86_expr_as_double(f, value)
		x86_emit(f, "movq (%%rsp), %%rcx")
		if offset > 0 {
			x86_emit(f, "addq $%d, %%rcx", offset)
		}
		x86_store_float(f, type_id)
		return
	}
	x86_expr(f, value)
	x86_emit(f, "movq (%%rsp), %%rcx")
	if offset > 0 {
		x86_emit(f, "addq $%d, %%rcx", offset)
	}
	x86_store(f, type_id)
}

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------

// x86_global_declaration writes a global variable with its initial value, or
// reserves it in .bss when it has none.
// x86_declaration_initializes says whether any declarator of a declaration has an
// initial value.
x86_declaration_initializes :: proc(f: ^X86, declaration: Declaration) -> bool {
	for item in ast_list(f.c.ast, declaration.items) {
		if init_declarator, ok := f.c.ast.nodes[item].data.(InitDeclarator); ok && init_declarator.init != NULL_NODE {
			return true
		}
	}
	return false
}

x86_global_declaration :: proc(f: ^X86, declaration: Declaration) {
	if !x86_global_written(f, declaration) {
		return
	}
	for item in ast_list(f.c.ast, declaration.items) {
		x86_global_declared_item(f, item)
	}
}

// x86_global_written says whether a declaration at file scope puts an object in this
// file: a typedef and a thread-local one do not, and neither does an extern
// declaration without an initializer, which is only a promise that another file has
// the object (6.9.2p2).
@(private = "file")
x86_global_written :: proc(f: ^X86, declaration: Declaration) -> bool {
	if declaration.specs.storage == .Typedef || declaration_is_thread_local(declaration.specs) {
		return false
	}
	return declaration.specs.storage != .Extern || x86_declaration_initializes(f, declaration)
}

// x86_global_declared_item writes one object a declaration at file scope declares,
// into .bss when it has no initializer and .data when it has one.
@(private = "file")
x86_global_declared_item :: proc(f: ^X86, item: NodeId) {
	init_declarator := f.c.ast.nodes[item].data.(InitDeclarator)
	name, ok := declarator_name(f.c.ast, f.c.pool, init_declarator.declarator)
	if !ok {
		return
	}
	label := pool_string(f.c.pool, name)
	symbol := x86_symbol_of(f, init_declarator.declarator)
	// A function declaration declares a function, which is not data.
	if symbol == NO_SYMBOL || f.c.sema.symbols[symbol].kind == .Function {
		return
	}
	type_id := f.c.sema.symbols[symbol].type
	size := type_size(&f.c.pool.types, type_id)
	// A declaration may repeat another one; the object is written once, and by the
	// declaration that gives it its value when there is one (6.9.2).
	if f.emitted[symbol] || (init_declarator.init == NULL_NODE && f.initialized[symbol]) {
		return
	}
	f.emitted[symbol] = true
	alignment := max(max(f.c.sema.symbols[symbol].alignment, type_align(&f.c.pool.types, type_id)), u64(X86_SLOT))
	// An object another file may name is a symbol of the program, not of this file:
	// only a static one is private to it (6.2.2p3).
	if f.c.sema.symbols[symbol].storage != .Static {
		fmt.sbprintf(f.b, "\t.globl %s\n", label)
	}
	if init_declarator.init == NULL_NODE {
		strings_write_line(f.b, "\t.bss")
		fmt.sbprintf(f.b, "\t.align %d\n", alignment)
		fmt.sbprintf(f.b, "%s:\n\t.zero %d\n", label, size)
		return
	}
	strings_write_line(f.b, "\t.data")
	fmt.sbprintf(f.b, "\t.align %d\n", alignment)
	fmt.sbprintf(f.b, "%s:\n", label)
	x86_global_initializer(f, init_declarator.init, type_id)
}

// x86_global_initializer writes the bytes of the initial value of a global object.
@(private = "file")
x86_global_initializer :: proc(f: ^X86, init: NodeId, type_id: TypeId) {
	if list, is_list := f.c.ast.nodes[init].data.(InitList); is_list {
		if literal, is_string := x86_braced_string(f, list); is_string && x86_is_char_array(f, type_id) {
			x86_global_string(f, literal, type_id)
			return
		}
		x86_global_list(f, list, type_id)
		return
	}
	if literal, is_literal := f.c.ast.nodes[init].data.(StringLiteral); is_literal && x86_is_char_array(f, type_id) {
		x86_global_string(f, literal, type_id)
		return
	}
	x86_global_value(f, init, type_id)
}

// x86_global_list writes a braced initializer for a global variable. The object
// has to be written out byte for byte, padding included, because .data holds it
// as it will be in memory; the walk is the same one a local initializer uses.
x86_global_list :: proc(f: ^X86, init: InitList, type_id: TypeId) -> u64 {
	if x86_init_has_designators(f, init) || x86_record_has_bit_field(f, type_id) ||
	   x86_global_list_elides(f, init, type_id) {
		return x86_global_buffer_list(f, init, type_id)
	}
	types := &f.c.pool.types
	written := u64(0)
	index := u64(0)
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		element_size := type_size(types, data.element)
		for item in ast_list(f.c.ast, init.items) {
			item_data := f.c.ast.nodes[item].data.(InitItem)
			written += x86_global_pad(f, written, index * element_size)
			written += x86_global_item(f, item_data.value, data.element)
			index += 1
		}
	case RecordType:
		fields := types_fields(types, data)
		for item in ast_list(f.c.ast, init.items) {
			item_data := f.c.ast.nodes[item].data.(InitItem)
			if index >= u64(len(fields)) {
				break
			}
			written += x86_global_pad(f, written, field_offset(types, data, int(index)))
			written += x86_global_item(f, item_data.value, fields[index].type)
			index += 1
		}
	}
	return written + x86_global_pad(f, written, type_size(types, type_id))
}

// x86_global_list_elides says whether a list leaves the braces off a nested
// aggregate, which the plain walk below cannot follow: the values fill the leaves
// of the sub-object one after another (6.7.8p20). Such a list is written through
// the buffer instead, where the cursor follows the place of every value.
@(private = "file")
x86_global_list_elides :: proc(f: ^X86, init: InitList, type_id: TypeId) -> bool {
	types := &f.c.pool.types
	#partial switch data in types_get(types, type_id).data {
	case ArrayType:
		for item in ast_list(f.c.ast, init.items) {
			if x86_global_value_elides(f, f.c.ast.nodes[item].data.(InitItem).value, data.element) {
				return true
			}
		}
	case RecordType:
		fields := types_fields(types, data)
		for item, index in ast_list(f.c.ast, init.items) {
			if index >= len(fields) {
				break
			}
			if x86_global_value_elides(f, f.c.ast.nodes[item].data.(InitItem).value, fields[index].type) {
				return true
			}
		}
	}
	return false
}

// x86_global_value_elides says whether one value leaves the braces off the place it
// fills.
@(private = "file")
x86_global_value_elides :: proc(f: ^X86, value: NodeId, place: TypeId) -> bool {
	types := &f.c.pool.types
	if list, is_list := f.c.ast.nodes[value].data.(InitList); is_list {
		return x86_global_list_elides(f, list, place)
	}
	if _, is_string := f.c.ast.nodes[value].data.(StringLiteral); is_string {
		return false
	}
	// A value of the place's own type fills it whole, braces or no braces (6.7.8p13).
	if type_same_unqualified(types, f.c.ast.nodes[value].type, place) {
		return false
	}
	return x86_is_record(types, place) || type_is_array(types, place)
}

// x86_global_item writes one value of a braced initializer, which may be a braced
// initializer of its own.
x86_global_item :: proc(f: ^X86, value: NodeId, type_id: TypeId) -> u64 {
	if list, is_list := f.c.ast.nodes[value].data.(InitList); is_list {
		return x86_global_list(f, list, type_id)
	}
	// A string literal fills an array of char with its characters, even with the
	// braces left off (6.7.8p14, p20).
	if literal, is_string := f.c.ast.nodes[value].data.(StringLiteral); is_string && x86_is_char_array(f, type_id) {
		x86_global_string(f, literal, type_id)
		return type_size(&f.c.pool.types, type_id)
	}
	x86_global_value(f, value, type_id)
	return type_size(&f.c.pool.types, type_id)
}

// x86_global_buffer_list writes a list into a buffer first: .data is written in
// order, so a designator can name a place before the one already written (6.7.8p6),
// and a bit-field can be put into a storage unit the fields after it share
// (6.7.2.1).
x86_global_buffer_list :: proc(f: ^X86, init: InitList, type_id: TypeId) -> u64 {
	size := int(type_size(&f.c.pool.types, type_id))
	bytes := make([]u8, size, context.temp_allocator)
	fixups := make([dynamic]X86Fixup, context.temp_allocator)
	x86_global_list_bytes(f, init, type_id, 0, bytes, &fixups)
	// The bytes go out in order, and an address takes eight of them: it is written
	// as a .quad where it stands, and the bytes under it are skipped.
	at := u64(0)
	for at < u64(size) {
		label := ""
		found := false
		for fixup in fixups {
			if fixup.at == at {
				label = fixup.label
				found = true
			}
		}
		if found {
			fmt.sbprintf(f.b, "\t.quad %s\n", label)
			at += 8
			continue
		}
		fmt.sbprintf(f.b, "\t.byte %d\n", bytes[at])
		at += 1
	}
	return u64(size)
}

// X86Fixup is an address in a buffer an object with static storage duration is
// built in: the distance from the start of the object, and the address itself as
// the label and the distance into the object it names.
X86Fixup :: struct {
	at:    u64,
	label: string,
}

// x86_global_list_bytes writes a braced initializer into the buffer an object with
// static storage duration is built in, at a distance from its start: the buffer form
// of x86_global_list, which writes .data in order and cannot go back for a designator
// (6.7.8p6). Each item goes to the place the walk has reached, the same walk a local
// initializer uses.
x86_global_list_bytes :: proc(f: ^X86, init: InitList, type_id: TypeId, at: u64, bytes: []u8, fixups: ^[dynamic]X86Fixup) {
	w := InitWalk{ast = f.c.ast, pool = f.c.pool, sema = f.c.sema}
	if value, is_string := init_braced_string(w, init); is_string && init_is_char_array(w, type_id) {
		x86_global_bytes(f, value, type_id, at, bytes, fixups)
		return
	}
	cursor := init_cursor_start(w, type_id)
	for item in ast_list(f.c.ast, init.items) {
		item_data := f.c.ast.nodes[item].data.(InitItem)
		if len(ast_list(f.c.ast, item_data.designators)) > 0 {
			if !init_cursor_designate(w, type_id, item_data.designators, &cursor) {
				continue
			}
		}
		if cursor.done {
			return
		}
		place, offset := init_cursor_place(w, type_id, cursor)
		// Braces left out of a nested aggregate: the value fills its first leaf, and
		// the items after it fill the rest (6.7.8p20).
		if !init_item_whole(w, item_data.value, place) {
			init_cursor_descend(w, type_id, &cursor)
			place, offset = init_cursor_place(w, type_id, cursor)
		}
		if bits, field_type, is_bit_field := init_cursor_bit_field(w, type_id, cursor); is_bit_field {
			x86_global_bits(f, item_data.value, field_type, at + offset, bytes, bits)
		} else {
			x86_global_bytes(f, item_data.value, place, at + offset, bytes, fixups)
		}
		init_cursor_advance(w, type_id, &cursor)
	}
}

// x86_global_bytes writes one constant of a list into the buffer an object with
// static storage duration is built in, at its place in the object.
x86_global_bytes :: proc(f: ^X86, init: NodeId, type_id: TypeId, at: u64, bytes: []u8, fixups: ^[dynamic]X86Fixup) {
	if list, is_list := f.c.ast.nodes[init].data.(InitList); is_list {
		x86_global_list_bytes(f, list, type_id, at, bytes, fixups)
		return
	}
	// A string literal fills an array of char with its characters; anywhere else it
	// is the address of the first one, which is the case below.
	if literal, is_string := f.c.ast.nodes[init].data.(StringLiteral); is_string && x86_is_char_array(f, type_id) {
		// The characters, then the null that ends them, then zeroes to the end of
		// the array.
		size := int(type_size(&f.c.pool.types, type_id))
		for index in 0 ..< min(size, len(literal.value) + 1) {
			byte := index < len(literal.value) ? literal.value[index] : u8(0)
			if at + u64(index) < u64(len(bytes)) {
				bytes[at + u64(index)] = byte
			}
		}
		return
	}
	// An address is not made of bytes: it is recorded where it stands, and written
	// as a .quad when the object goes out.
	if label, is_address := x86_global_address(f, init, type_id); is_address {
		append(fixups, X86Fixup{at = at, label = label})
		return
	}
	// A real value gives the real part of a complex object and leaves the imaginary
	// part zero, which is the zero the buffer already holds (6.7.8p11).
	if x86_is_complex(&f.c.pool.types, type_id) {
		element := x86_complex_element(&f.c.pool.types, type_id)
		// An imaginary constant fills the imaginary part (6.4.4.2p4).
		if literal, is_float := f.c.ast.nodes[init].data.(FloatLiteral); is_float && literal.imaginary {
			x86_global_bytes(f, init, element, at + type_size(&f.c.pool.types, element), bytes, fixups)
			return
		}
		x86_global_bytes(f, init, element, at, bytes, fixups)
		return
	}
	if literal, is_float := f.c.ast.nodes[init].data.(FloatLiteral); is_float {
		value, ok := float_literal_value(literal)
		if !ok {
			codegen_error(f.c, init, "cannot read the floating point constant %s", literal.text)
			return
		}
		if type_size(&f.c.pool.types, type_id) == 4 {
			x86_put_bits(bytes, at, u64(transmute(u32)f32(value)), 4)
			return
		}
		x86_put_bits(bytes, at, transmute(u64)value, 8)
		return
	}
	value, ok := sema_constant(f.c.sema, init)
	if !ok {
		codegen_error(f.c, init, "the initial value of a global variable must be a constant")
		return
	}
	x86_put_bits(bytes, at, u64(value), int(type_size(&f.c.pool.types, type_id)))
}

// x86_record_has_bit_field says whether a record, or an array of records, holds a
// bit-field: a list that fills one is written through a buffer, where a field's
// bits can be put into the storage unit the fields around it share (6.7.2.1).
x86_record_has_bit_field :: proc(f: ^X86, type_id: TypeId) -> bool {
	types := &f.c.pool.types
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case ArrayType:
		return x86_record_has_bit_field(f, data.element)
	case RecordType:
		for field in types_fields(types, data) {
			if field.bit_width >= 0 {
				return true
			}
		}
	}
	return false
}

// x86_global_bits writes one bit-field of an object with static storage duration
// into its buffer: the storage unit is read from the buffer, the field's bits are
// replaced, and the unit is written back, so the fields that share it keep their
// own bits (6.7.2.1).
x86_global_bits :: proc(f: ^X86, init: NodeId, field_type: TypeId, at: u64, bytes: []u8, bits: BitField) {
	unit_size := int(type_size(&f.c.pool.types, field_type))
	value, ok := sema_constant(f.c.sema, init)
	if !ok {
		codegen_error(f.c, init, "the initial value of a global variable must be a constant")
		return
	}
	unit := u64(0)
	for index in 0 ..< unit_size {
		if at + u64(index) < u64(len(bytes)) {
			unit |= u64(bytes[at + u64(index)]) << (8 * u64(index))
		}
	}
	mask := bit_field_mask(bits.width) << bits.bit_offset
	unit = (unit & ~mask) | ((u64(value) << bits.bit_offset) & mask)
	x86_put_bits(bytes, at, unit, unit_size)
}

// x86_put_bits writes the low bytes of a value into a buffer, least significant
// first, which is how the object holds it.
x86_put_bits :: proc(bytes: []u8, at: u64, value: u64, size: int) {
	for index in 0 ..< size {
		if at + u64(index) < u64(len(bytes)) {
			bytes[at + u64(index)] = u8(value >> (8 * u64(index)))
		}
	}
}

// x86_global_pad writes the zeroes that separate what is already written from the
// place the next value goes, and says how many it wrote.
x86_global_pad :: proc(f: ^X86, written, at: u64) -> u64 {
	if at <= written {
		return 0
	}
	fmt.sbprintf(f.b, "\t.zero %d\n", at - written)
	return at - written
}

// x86_global_address is the label of the object a pointer initializer points at,
// when it points at one: &x, the name of an array or a function, or a string
// literal. C calls these address constants (6.6); the assembler resolves the
// symbol, so no number is worked out here.
@(private = "file")
x86_global_address :: proc(f: ^X86, init: NodeId, place: TypeId) -> (label: string, ok: bool) {
	types := &f.c.pool.types
	#partial switch data in f.c.ast.nodes[init].data {
	case UnaryExpr:
		if data.op == .AddressOf {
			if name, offset, found := x86_global_address_of(f, data.operand); found {
				return x86_address_with_offset(f, name, offset), true
			}
		}
	case IdentExpr:
		if symbol := f.c.ast.nodes[init].symbol; symbol != NO_SYMBOL {
			// An enumerator is a constant, not an object: its name is its value and
			// not the address of a symbol (6.7.8p4).
			if f.c.sema.symbols[symbol].kind == .Enumerator {
				return "", false
			}
			return x86_symbol_label(f, symbol), true
		}
		return data.name, true
	case StringLiteral:
		return codegen_string_label(f.c, data.value), true
	case ParenExpr:
		return x86_global_address(f, data.inner, place)
	case BinaryExpr:
		return x86_stepped_global_address(f, data)
	case IntLiteral:
		// The null pointer constant is an address too (6.3.2.3), but only where a
		// pointer is what is being written: a zero in an array of int is the integer
		// zero, and takes the room of an int rather than the room of a pointer.
		if data.value == 0 && type_is_pointer(types, type_strip_atomic(types, place)) {
			return "0", true
		}
	case CastExpr:
		// A cast of an address constant to a pointer type is an address constant
		// too (6.6p9); a cast to an integer type is not one (6.6p6).
		if !type_is_pointer(types, type_strip_atomic(types, f.c.ast.nodes[init].type)) {
			return "", false
		}
		return x86_global_address(f, data.operand, place)
	}
	return "", false
}

// x86_address_with_offset is the assembly for a label plus a distance, which is how
// an address constant names an element inside an object.
x86_address_with_offset :: proc(f: ^X86, label: string, offset: u64) -> string {
	if offset == 0 {
		return label
	}
	return fmt.tprintf("%s+%d", label, offset)
}

// x86_global_address_of is the label an address constant names and how far into it
// the constant points, which is what a subscript of an object with static storage
// duration is (6.6p9).
x86_global_address_of :: proc(f: ^X86, node: NodeId) -> (label: string, offset: u64, ok: bool) {
	types := &f.c.pool.types
	#partial switch data in f.c.ast.nodes[node].data {
	case IdentExpr:
		// An object declared static in a block is written under a name of its own,
		// which is the name an address constant of it has to use.
		if symbol := f.c.ast.nodes[node].symbol; symbol != NO_SYMBOL {
			return x86_symbol_label(f, symbol), 0, true
		}
		return data.name, 0, true
	case StringLiteral:
		return codegen_string_label(f.c, data.value), 0, true
	case IndexExpr:
		base, at, found := x86_global_address_of(f, data.array)
		if !found {
			return "", 0, false
		}
		index, constant := sema_constant(f.c.sema, data.index)
		if !constant || index < 0 {
			return "", 0, false
		}
		element := x86_element_type(types, f.c.ast.nodes[data.array].type)
		return base, at + u64(index) * type_size(types, element), true
	case MemberExpr:
		// "&v.b" is the object's label plus how far into it the member sits
		// (6.6p9); an arrow reaches through a pointer, which is not a constant.
		if data.is_arrow {
			return "", 0, false
		}
		base, at, found := x86_global_address_of(f, data.object)
		if !found {
			return "", 0, false
		}
		object_type := f.c.ast.nodes[data.object].type
		record, is_record := types_get(types, object_type).data.(RecordType)
		if !is_record {
			return "", 0, false
		}
		name := pool_intern_string(f.c.pool, data.name)
		path := make([dynamic]int, context.temp_allocator)
		if !record_field_path(types, record, name, &path) {
			return "", 0, false
		}
		return base, at + record_field_offset(types, record, path[:]), true
	case ParenExpr:
		return x86_global_address_of(f, data.inner)
	case UnaryExpr:
		if data.op == .AddressOf {
			return x86_global_address_of(f, data.operand)
		}
	}
	return "", 0, false
}

// x86_stepped_global_address is an address constant moved along an object by an
// integer constant expression: the assembler writes the label and the distance,
// which is what "values + 1" and "&values[4] - 3" are (6.6p9).
@(private = "file")
x86_stepped_global_address :: proc(f: ^X86, expression: BinaryExpr) -> (label: string, ok: bool) {
	types := &f.c.pool.types
	if expression.op != .Add && expression.op != .Sub {
		return "", false
	}
	address_side := expression.left
	integer_side := expression.right
	if !x86_names_an_object(f, expression.left) {
		// A sum names its object on either side, but a difference only on the left.
		if expression.op == .Sub || !x86_names_an_object(f, expression.right) {
			return "", false
		}
		address_side, integer_side = expression.right, expression.left
	}
	base, at, found := x86_global_address_of(f, address_side)
	if !found {
		return "", false
	}
	steps, constant := sema_constant(f.c.sema, integer_side)
	if !constant {
		return "", false
	}
	element := x86_element_type(types, f.c.ast.nodes[address_side].type)
	distance := steps * i64(type_size(types, element))
	if expression.op == .Sub {
		distance = -distance
	}
	total := i64(at) + distance
	if total < 0 {
		return "", false
	}
	return x86_address_with_offset(f, base, u64(total)), true
}

// x86_names_an_object says whether an expression's type is one whose value is the
// address of an object: a pointer, or an array, which stands for the address of
// its first element.
@(private = "file")
x86_names_an_object :: proc(f: ^X86, node: NodeId) -> bool {
	types := &f.c.pool.types
	value := type_strip_atomic(types, f.c.ast.nodes[node].type)
	return type_is_pointer(types, value) || type_is_array(types, value)
}

// x86_global_float writes a floating point initial value as the bits the object
// holds, since .data takes bytes and not numbers.
x86_global_float :: proc(f: ^X86, node: NodeId, literal: FloatLiteral, type_id: TypeId) {
	// An 80 bit value is written by the assembler itself, from the digits of the
	// literal, which is where its extra precision comes from.
	if x86_is_long_double(&f.c.pool.types, type_id) {
		text := strings.trim_right(literal.text, "lL")
		fmt.sbprintf(f.b, "\t.tfloat %s\n", text)
		// The assembler writes ten bytes for a .tfloat, and the object gives the
		// value sixteen, so the rest is written out here: what follows would
		// otherwise start six bytes too early.
		if rest := type_size(&f.c.pool.types, type_id) - 10; rest > 0 {
			fmt.sbprintf(f.b, "\t.zero %d\n", rest)
		}
		return
	}
	value, ok := float_literal_value(literal)
	if !ok {
		codegen_error(f.c, node, "cannot read the floating point constant %s", literal.text)
		return
	}
	if type_size(&f.c.pool.types, type_id) == 4 {
		fmt.sbprintf(f.b, "\t.long %d\n", transmute(u32)f32(value))
		return
	}
	fmt.sbprintf(f.b, "\t.quad %d\n", transmute(u64)value)
}

// x86_global_float_value writes a floating point value as the bytes the object
// holds.
x86_global_float_value :: proc(f: ^X86, value: f64, type_id: TypeId) {
	size := type_size(&f.c.pool.types, type_id)
	if size == 4 {
		fmt.sbprintf(f.b, "\t.long %d\n", transmute(u32)f32(value))
		return
	}
	if size > 8 {
		// An 80 bit value is written by the assembler from its digits; the digits
		// are enough for the value a double holds, which is the precision this
		// compiler gives a long double constant (6.4.4.2p5).
		fmt.sbprintf(f.b, "\t.tfloat %.17g\n", value)
		if rest := size - 10; rest > 0 {
			fmt.sbprintf(f.b, "\t.zero %d\n", rest)
		}
		return
	}
	fmt.sbprintf(f.b, "\t.quad %d\n", transmute(u64)value)
}

// x86_global_string writes an array of char that a string literal initializes: the
// characters, the null that ends them, and zeros to the end of the array.
x86_global_string :: proc(f: ^X86, literal: StringLiteral, type_id: TypeId) {
	for index in 0 ..< int(type_size(&f.c.pool.types, type_id)) {
		value := u8(0)
		if index < len(literal.value) {
			value = literal.value[index]
		}
		fmt.sbprintf(f.b, "\t.byte %d\n", value)
	}
}

// x86_global_value writes the bytes of a constant initializer.
// x86_strlen counts the characters before the null that ends a string, a byte at a
// time (7.24.6.3).
@(private = "file")
x86_strlen :: proc(f: ^X86, expression: StrlenExpr) {
	loop := codegen_label(f.c, "strlen_loop")
	done := codegen_label(f.c, "strlen_done")
	x86_expr(f, expression.string)
	x86_emit(f, "movq %%rax, %%rdi")
	x86_emit(f, "xorl %%eax, %%eax")
	x86_label_line(f, loop)
	x86_emit(f, "cmpb $0, (%%rdi,%%rax)")
	x86_emit(f, "je %s", done)
	x86_emit(f, "incq %%rax")
	x86_emit(f, "jmp %s", loop)
	x86_label_line(f, done)
}

// x86_memory_builtin is one of the copies a header asks the compiler for: the three
// values go into the registers the string instructions read, and the value of the
// expression is the address of the object written (7.24.1).
@(private = "file")
x86_memory_builtin :: proc(f: ^X86, expression: MemoryBuiltinExpr) {
	if expression.kind == .Memset {
		x86_memset_builtin(f, expression)
		return
	}
	x86_expr(f, expression.to)
	x86_emit(f, "pushq %%rax")
	x86_emit(f, "movq %%rax, %%rdi")
	x86_expr(f, expression.from)
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.count)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rsi")
	// The destination is the value, and the copy leaves it in %rax for the caller.
	x86_emit(f, "popq %%rax")
	if expression.kind == .Memcpy {
		x86_emit(f, "rep movsb")
		return
	}
	// A copy that may overlap goes backwards when the destination is above the
	// source, which is the only case a forward copy gets wrong (7.24.2.2).
	backwards := codegen_label(f.c, "memmove_back")
	done := codegen_label(f.c, "memmove_done")
	x86_emit(f, "cmpq %%rsi, %%rdi")
	x86_emit(f, "ja %s", backwards)
	x86_emit(f, "rep movsb")
	x86_emit(f, "jmp %s", done)
	x86_label_line(f, backwards)
	x86_emit(f, "leaq -1(%%rdi,%%rcx), %%rdi")
	x86_emit(f, "leaq -1(%%rsi,%%rcx), %%rsi")
	x86_emit(f, "std")
	x86_emit(f, "rep movsb")
	x86_emit(f, "cld")
	x86_label_line(f, done)
}

// x86_memset_builtin writes one byte over and over, which is what stosb is for.
@(private = "file")
x86_memset_builtin :: proc(f: ^X86, expression: MemoryBuiltinExpr) {
	x86_expr(f, expression.to)
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.from)
	x86_emit(f, "pushq %%rax")
	x86_expr(f, expression.count)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_emit(f, "popq %%rdx")
	// %rsi keeps the destination, since the byte has to sit in %al to be written.
	x86_emit(f, "popq %%rsi")
	x86_emit(f, "movq %%rsi, %%rdi")
	x86_emit(f, "movb %%dl, %%al")
	x86_emit(f, "rep stosb")
	x86_emit(f, "movq %%rsi, %%rax")
}

// x86_bit_builtin is one of the bit builtins, which the machine has an instruction
// or two for: the operand is brought to the width the name asks for and the answer
// is left in %rax (7.1.4p1).
@(private = "file")
x86_bit_builtin :: proc(f: ^X86, node: NodeId, expression: BitBuiltinExpr) {
	x86_expr(f, expression.operand)
	wide := expression.width == 8
	switch expression.kind {
	case .Bswap:
		switch expression.width {
		case 2:
			x86_emit(f, "movzwl %%ax, %%eax")
			x86_emit(f, "rolw $8, %%ax")
		case 4:
			x86_emit(f, "movl %%eax, %%eax")
			x86_emit(f, "bswapl %%eax")
		case:
			x86_emit(f, "bswapq %%rax")
		}
	case .Clz:
		// bsr finds the highest bit that is set, and clz counts from the other end.
		// The count of a zero is undefined, which is what C says of it (7.1.4p1).
		if wide {
			x86_emit(f, "bsrq %%rax, %%rax")
			x86_emit(f, "xorq $63, %%rax")
		} else {
			x86_emit(f, "movl %%eax, %%eax")
			x86_emit(f, "bsrl %%eax, %%eax")
			x86_emit(f, "xorl $31, %%eax")
		}
	case .Ctz:
		// bsf finds the lowest bit that is set; the count of a zero is undefined.
		if wide {
			x86_emit(f, "bsfq %%rax, %%rax")
		} else {
			x86_emit(f, "movl %%eax, %%eax")
			x86_emit(f, "bsfl %%eax, %%eax")
		}
	case .Ffs:
		// ffs is one more than the count of trailing zeros, and zero for a zero
		// argument, which is the one place bsf cannot answer (7.1.4p1).
		done := codegen_label(f.c, "ffs")
		if wide {
			x86_emit(f, "bsfq %%rax, %%rax")
		} else {
			x86_emit(f, "movl %%eax, %%eax")
			x86_emit(f, "bsfl %%eax, %%eax")
		}
		x86_emit(f, "movq $0, %%rcx")
		x86_emit(f, "jz %s", done)
		x86_emit(f, "leaq 1(%%rax), %%rcx")
		x86_label_line(f, done)
		x86_emit(f, "movq %%rcx, %%rax")
	case .Popcount:
		// The count of set bits by adding the bits up in place, a mask at a time.
		if wide {
			x86_emit(f, "movq %%rax, %%rcx")
			x86_emit(f, "shrq $1, %%rcx")
			x86_emit(f, "movabsq $0x5555555555555555, %%rdx")
			x86_emit(f, "andq %%rdx, %%rcx")
			x86_emit(f, "subq %%rcx, %%rax")
			x86_emit(f, "movabsq $0x3333333333333333, %%rdx")
			x86_emit(f, "movq %%rax, %%rcx")
			x86_emit(f, "andq %%rdx, %%rax")
			x86_emit(f, "shrq $2, %%rcx")
			x86_emit(f, "andq %%rdx, %%rcx")
			x86_emit(f, "addq %%rcx, %%rax")
			x86_emit(f, "movq %%rax, %%rcx")
			x86_emit(f, "shrq $4, %%rcx")
			x86_emit(f, "addq %%rcx, %%rax")
			x86_emit(f, "movabsq $0x0F0F0F0F0F0F0F0F, %%rdx")
			x86_emit(f, "andq %%rdx, %%rax")
			x86_emit(f, "movabsq $0x0101010101010101, %%rdx")
			x86_emit(f, "imulq %%rdx, %%rax")
			x86_emit(f, "shrq $56, %%rax")
		} else {
			x86_emit(f, "movl %%eax, %%ecx")
			x86_emit(f, "shrl $1, %%ecx")
			x86_emit(f, "andl $0x55555555, %%ecx")
			x86_emit(f, "subl %%ecx, %%eax")
			x86_emit(f, "movl %%eax, %%ecx")
			x86_emit(f, "andl $0x33333333, %%eax")
			x86_emit(f, "shrl $2, %%ecx")
			x86_emit(f, "andl $0x33333333, %%ecx")
			x86_emit(f, "addl %%ecx, %%eax")
			x86_emit(f, "movl %%eax, %%ecx")
			x86_emit(f, "shrl $4, %%ecx")
			x86_emit(f, "addl %%ecx, %%eax")
			x86_emit(f, "andl $0x0F0F0F0F, %%eax")
			x86_emit(f, "imull $0x01010101, %%eax, %%eax")
			x86_emit(f, "shrl $24, %%eax")
		}
	}
	_ = node
}

// x86_complex_value builds the complex value two real numbers make, in the slot of
// the node: each part is read as a double and written back as a half of the complex
// kind, and the address of the value is left in %rax, which is where a complex value
// is.
@(private = "file")
x86_complex_value :: proc(f: ^X86, node: NodeId, expression: ComplexExpr) {
	half := x86_complex_half(&f.c.pool.types, f.c.ast.nodes[node].type)
	offset := x86_complex_temp(f, node)
	x86_expr_as_double(f, expression.real)
	x86_emit(f, "leaq -%d(%%rbp), %%rcx", offset)
	x86_complex_store_half(f, "%xmm0", "%rcx", half, 0)
	x86_expr_as_double(f, expression.imaginary)
	x86_emit(f, "leaq -%d(%%rbp), %%rcx", offset)
	x86_complex_store_half(f, "%xmm0", "%rcx", half, half)
	x86_emit(f, "leaq -%d(%%rbp), %%rax", offset)
}

// x86_alloca makes room on the stack for an object whose size is only known while
// the program runs: the stack pointer is lowered by that many bytes, rounded to 16
// so the calls after it stay aligned, and the address of the room is the value. The
// room lasts until the function returns, which is what __builtin_alloca promises
// (7.22.3).
@(private = "file")
x86_alloca :: proc(f: ^X86, expression: AllocaExpr) {
	x86_expr(f, expression.size)
	x86_emit(f, "addq $15, %%rax")
	x86_emit(f, "andq $-16, %%rax")
	x86_emit(f, "subq %%rax, %%rsp")
	x86_emit(f, "movq %%rsp, %%rax")
}

x86_global_value :: proc(f: ^X86, init: NodeId, type_id: TypeId) {
	if label, is_address := x86_global_address(f, init, type_id); is_address {
		fmt.sbprintf(f.b, "\t.quad %s\n", label)
		return
	}
	// A real value gives the real part of a complex object and leaves the imaginary
	// part zero (6.7.8p11).
	if x86_is_complex(&f.c.pool.types, type_id) {
		element := x86_complex_element(&f.c.pool.types, type_id)
		if literal, is_float := f.c.ast.nodes[init].data.(FloatLiteral); is_float {
			// An imaginary constant fills the imaginary part, so the real part is
			// written out as zeros before it (6.4.4.2p4).
			if literal.imaginary {
				fmt.sbprintf(f.b, "\t.zero %d\n", type_size(&f.c.pool.types, element))
			}
			x86_global_float(f, init, literal, element)
			rest := type_size(&f.c.pool.types, type_id) - type_size(&f.c.pool.types, element)
			if !literal.imaginary && rest > 0 {
				fmt.sbprintf(f.b, "\t.zero %d\n", rest)
			}
			return
		}
	}
	if x86_is_bool(&f.c.pool.types, type_id) {
		// A floating point constant converted to a _Bool is 0 or 1, by comparing it
		// with zero (6.3.1.2, 6.6p6).
		if folded, ok := sema_constant_double(f.c.sema, init); ok {
			fmt.sbprintf(f.b, "\t.byte %d\n", folded != 0 ? 1 : 0)
			return
		}
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		// A floating point object may start with a floating constant expression, and
		// the value of one is worked out where the constants are folded (6.6p6).
		_, is_literal := f.c.ast.nodes[init].data.(FloatLiteral)
		if !(is_literal && x86_is_long_double(&f.c.pool.types, type_id)) {
			if folded, ok := sema_constant_double(f.c.sema, init); ok {
				x86_global_float_value(f, folded, type_id)
				return
			}
		}
		if literal, is_float := f.c.ast.nodes[init].data.(FloatLiteral); is_float {
			x86_global_float(f, init, literal, type_id)
			return
		}
	}
	value, ok := sema_constant(f.c.sema, init)
	if !ok {
		codegen_error(f.c, init, "the initial value of a global variable must be a constant")
		value = 0
	}
	// A _Bool object holds 0 or 1 whatever the constant was (6.3.1.2).
	if x86_is_bool(&f.c.pool.types, type_id) && value != 0 {
		value = 1
	}
	size := max(type_size(&f.c.pool.types, type_id), 1)
	switch size {
	case 1:
		fmt.sbprintf(f.b, "\t.byte %d\n", value)
	case 2:
		fmt.sbprintf(f.b, "\t.value %d\n", value)
	case 4:
		fmt.sbprintf(f.b, "\t.long %d\n", value)
	case:
		fmt.sbprintf(f.b, "\t.quad %d\n", value)
	}
}

strings_write_line :: proc(b: ^strings.Builder, line: string) {
	strings.write_string(b, line)
	strings.write_byte(b, '\n')
}

// x86_is_record reports whether a type is a struct or a union, which are copied
// rather than loaded into a register.
x86_is_record :: proc(types: ^Types, type_id: TypeId) -> bool {
	_, ok := types_get(types, type_strip_atomic(types, type_id)).data.(RecordType)
	return ok
}

// x86_member_object leaves the address of the object a member belongs to in %rax,
// and returns the type of that object.
@(private = "file")
x86_member_object :: proc(f: ^X86, expression: MemberExpr) -> TypeId {
	types := &f.c.pool.types
	if expression.is_arrow {
		x86_expr(f, expression.object)
		return x86_element_type(types, f.c.ast.nodes[expression.object].type)
	}
	x86_addr(f, expression.object)
	return f.c.ast.nodes[expression.object].type
}

// x86_member_field finds the member a member expression names.
@(private = "file")
x86_member_field :: proc(f: ^X86, expression: MemberExpr, object_type: TypeId) -> (record: RecordType, index: int, field: RecordField, ok: bool) {
	types := &f.c.pool.types
	found, is_record := types_get(types, object_type).data.(RecordType)
	if !is_record {
		return {}, 0, {}, false
	}
	name := pool_intern_string(f.c.pool, expression.name)
	for member, i in types_fields(types, found) {
		if member.name == name {
			return found, i, member, true
		}
	}
	return {}, 0, {}, false
}

// x86_is_bit_field reports whether a node names a bit-field member.
@(private = "file")
x86_is_bit_field :: proc(f: ^X86, node: NodeId) -> bool {
	data, is_member := f.c.ast.nodes[node].data.(MemberExpr)
	if !is_member {
		return false
	}
	types := &f.c.pool.types
	object_type := f.c.ast.nodes[data.object].type
	if data.is_arrow {
		object_type = x86_element_type(types, object_type)
	}
	_, _, field, ok := x86_member_field(f, data, object_type)
	return ok && field.bit_width >= 0
}

// x86_load_unit loads the storage unit of a bit-field into %rax from the address
// in %rcx, zero extended.
@(private = "file")
x86_load_unit :: proc(f: ^X86, size: u64) {
	switch size {
	case 1:
		x86_emit(f, "movzbl (%%rcx), %%eax")
	case 2:
		x86_emit(f, "movzwl (%%rcx), %%eax")
	case 4:
		x86_emit(f, "movl (%%rcx), %%eax")
	case:
		x86_emit(f, "movq (%%rcx), %%rax")
	}
}

// x86_store_unit writes %rax back into the storage unit of a bit-field, at the
// address in %rcx, as wide as the unit is.
@(private = "file")
x86_store_unit :: proc(f: ^X86, size: u64) {
	switch size {
	case 1:
		x86_emit(f, "movb %%al, (%%rcx)")
	case 2:
		x86_emit(f, "movw %%ax, (%%rcx)")
	case 4:
		x86_emit(f, "movl %%eax, (%%rcx)")
	case:
		x86_emit(f, "movq %%rax, (%%rcx)")
	}
}

// x86_load_bit_field reads a bit-field: the storage unit is loaded whole, the
// field's bits are shifted down and masked, and a signed field is sign extended
// from its width, which is how C says its value is read (6.7.2.1).
@(private = "file")
x86_load_bit_field :: proc(f: ^X86, node: NodeId, expression: MemberExpr) {
	types := &f.c.pool.types
	object_type := x86_member_object(f, expression)
	record, index, field, ok := x86_member_field(f, expression, object_type)
	if !ok {
		codegen_error(f.c, node, "there is no member named '%s'", expression.name)
		return
	}
	bits := bit_field_layout(types, record, index)
	if bits.byte_offset > 0 {
		x86_emit(f, "addq $%d, %%rax", bits.byte_offset)
	}
	x86_emit(f, "movq %%rax, %%rcx")
	x86_load_unit(f, type_size(types, field.type))
	if bits.bit_offset > 0 {
		x86_emit(f, "shrq $%d, %%rax", bits.bit_offset)
	}
	x86_and_immediate(f, bit_field_mask(bits.width))
	if x86_is_signed(types, field.type) && bits.width < 64 {
		x86_emit(f, "shlq $%d, %%rax", 64 - bits.width)
		x86_emit(f, "sarq $%d, %%rax", 64 - bits.width)
	}
}

// x86_and_immediate ANDs %rax with a constant, loading it into %r11 first when it
// is too large for the four byte immediate an instruction takes: the mask of a
// field that reaches into the top byte of its unit is 0xff000000 and up.
x86_and_immediate :: proc(f: ^X86, mask: u64) {
	x86_and_immediate_into(f, mask, "%rax")
}

// x86_and_immediate_r9 is the same for the value in %r9, which the store of a
// bit-field keeps the shifted field in.
x86_and_immediate_r9 :: proc(f: ^X86, mask: u64) {
	x86_and_immediate_into(f, mask, "%r9")
}

@(private = "file")
x86_and_immediate_into :: proc(f: ^X86, mask: u64, register: string) {
	value := i64(mask)
	if value >= -2147483648 && value <= 2147483647 {
		x86_emit(f, "andq $%d, %s", value, register)
		return
	}
	x86_emit(f, "movabsq $%d, %%r11", value)
	x86_emit(f, "andq %%r11, %s", register)
}

// x86_store_bit_field writes a bit-field with a read-modify-write of its storage
// unit, because the other fields that share the unit must keep their bits. The
// value of the assignment is the value stored, truncated to the field's width.
@(private = "file")
x86_store_bit_field :: proc(f: ^X86, node: NodeId, expression: MemberExpr, value: NodeId) {
	types := &f.c.pool.types
	object_type := x86_member_object(f, expression)
	record, index, field, ok := x86_member_field(f, expression, object_type)
	if !ok {
		codegen_error(f.c, node, "there is no member named '%s'", expression.name)
		return
	}
	bits := bit_field_layout(types, record, index)
	if bits.byte_offset > 0 {
		x86_emit(f, "addq $%d, %%rax", bits.byte_offset)
	}
	x86_emit(f, "pushq %%rax")
	x86_expr(f, value)
	x86_emit(f, "movq %%rax, %%r8")
	x86_emit(f, "popq %%rcx")
	x86_store_bits(f, field.type, bits)
}

// x86_store_bits writes the value in %r8 into the bits a field owns in the storage
// unit at the address in %rcx, and answers with the value stored, in %rax. The
// bits of the field are cleared in the unit and taken from the value, so the fields
// that share the unit keep theirs.
@(private = "file")
x86_store_bits :: proc(f: ^X86, field_type: TypeId, bits: BitField) {
	unit_size := type_size(&f.c.pool.types, field_type)
	x86_load_unit(f, unit_size)
	field_mask := bit_field_mask(bits.width) << bits.bit_offset
	x86_and_immediate(f, ~field_mask)
	x86_emit(f, "movq %%r8, %%r9")
	if bits.bit_offset > 0 {
		x86_emit(f, "shlq $%d, %%r9", bits.bit_offset)
	}
	x86_and_immediate_r9(f, field_mask)
	x86_emit(f, "orq %%r9, %%rax")
	x86_store_unit(f, unit_size)
	x86_emit(f, "movq %%r8, %%rax")
}

// x86_copy_record writes "a = b" for a struct or a union: the bytes of b are
// copied into a, which is what C says an assignment of those types does.
x86_copy_record :: proc(f: ^X86, expression: AssignExpr) {
	size := type_size(&f.c.pool.types, f.c.ast.nodes[expression.target].type)
	x86_addr(f, expression.target)
	x86_emit(f, "pushq %%rax")
	x86_addr(f, expression.value)
	x86_emit(f, "movq %%rax, %%rsi")
	x86_emit(f, "popq %%rdi")
	x86_emit(f, "movq %%rdi, %%rax")
	x86_emit(f, "movq $%d, %%rcx", size)
	x86_emit(f, "rep movsb")
}

// x86_inc_dec_float writes ++ and -- on a floating point object: the value is read
// as a double, one is added or subtracted there, and the result goes back as the
// kind of the object. The old value is what a postfix operator gives back.
@(private = "file")
x86_inc_dec_float :: proc(f: ^X86, node: NodeId, expression: UnaryExpr, type_id: TypeId) {
	postfix := expression.op == .PostIncrement || expression.op == .PostDecrement
	increment := expression.op == .PreIncrement || expression.op == .PostIncrement
	x86_addr(f, expression.operand)
	x86_emit(f, "movq %%rax, %%rcx")
	x86_load_float(f, type_id)
	if postfix {
		x86_emit(f, "movapd %%xmm0, %%xmm1")
	}
	x86_emit(f, "movsd %s(%%rip), %%xmm2", codegen_float_label(f.c, 1.0))
	if increment {
		x86_emit(f, "addsd %%xmm2, %%xmm0")
	} else {
		x86_emit(f, "subsd %%xmm2, %%xmm0")
	}
	x86_store_float(f, type_id)
	if postfix {
		x86_emit(f, "movapd %%xmm1, %%xmm0")
	}
}
