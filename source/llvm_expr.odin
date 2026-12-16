package main

// Expressions of the LLVM backend. Every expression is an LLVM value: an
// integer, a float, a pointer, or an aggregate (a struct or an array) as a
// whole. An object that has an address is reached through llvm_address, which
// leaves the pointer the object lives at, and reading or writing it is a load or
// a store of the object's type.

import "core:c"
import "core:strings"
import "llvm"

// llvm_value builds the code of an expression and returns its value.
llvm_value :: proc(l: ^Llvm, node: NodeId) -> llvm.LLVMValueRef {
	if node == NULL_NODE {
		return nil
	}
	#partial switch data in l.c.ast.nodes[node].data {
	case IdentExpr:
		return llvm_ident_value(l, node, data)
	case IntLiteral:
		// A constant inside an initializer of a compound literal carries no type of
		// its own, so an int is what it is.
		return llvm.LLVMConstInt(llvm_type(l, llvm_literal_type(l, node)), u64(data.value), 1)
	case CharLiteral:
		return llvm.LLVMConstInt(llvm_type(l, llvm_literal_type(l, node)), u64(data.value), 1)
	case FloatLiteral:
		return llvm_float_literal(l, node, data)
	case StringLiteral:
		return llvm_string_address(l, data)
	case ParenExpr:
		return llvm_value(l, data.inner)
	case IndexExpr, MemberExpr:
		if l.c.ast.nodes[node].type != TYPE_NONE && type_is_array(&l.c.pool.types, l.c.ast.nodes[node].type) {
			return llvm_address(l, node)
		}
		if llvm_is_bit_field(l, node) {
			return llvm_load_bit_field(l, node)
		}
		return llvm_load(l, llvm_address(l, node), l.c.ast.nodes[node].type)
	case UnaryExpr:
		return llvm_unary(l, node, data)
	case CastExpr:
		value := llvm_value(l, data.operand)
		return llvm_convert(l, value, l.c.ast.nodes[data.operand].type, l.c.ast.nodes[node].type)
	case BinaryExpr:
		return llvm_binary(l, node, data)
	case AssignExpr:
		return llvm_assign(l, node, data)
	case CondExpr:
		return llvm_conditional(l, node, data)
	case CommaExpr:
		value: llvm.LLVMValueRef
		for item in ast_list(l.c.ast, data.exprs) {
			value = llvm_value(l, item)
		}
		return value
	case CallExpr:
		return llvm_call(l, node, data)
	case VaStartExpr:
		llvm_va_start(l, data)
		return nil
	case VaArgExpr:
		return llvm_va_arg(l, node, data)
	case VaEndExpr:
		llvm_va_end(l, data)
		return nil
	case GenericExpr:
		return llvm_generic(l, data)
	case SizeofExpr:
		return llvm_sizeof(l, data)
	case SizeofTypeExpr:
		// The name may be a variable length array, whose size is a value worked out
		// from its bounds while the program runs, not a number the compiler knows.
		size := llvm_type_size(l, sema_type_name_type(l.c.sema, data.type))
		return llvm_convert(l, size, TYPE_LLONG, TYPE_ULONG)
	case AlignofExpr:
		return llvm.LLVMConstInt(llvm_type(l, TYPE_ULONG), type_align(&l.c.pool.types, sema_type_name_type(l.c.sema, data.type)), 0)
	case StrlenExpr:
		return llvm_strlen(l, data)
	case TrapExpr:
		// llvm.trap is the same instruction the x86 backend writes, and it does not
		// end the block, so the code after it stays where it is.
		params := make([dynamic]llvm.LLVMTypeRef, 0, 0, context.temp_allocator)
		made := llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), raw_data(params[:]), 0, 0)
		declared := llvm.LLVMGetNamedFunction(l.module, "llvm.trap")
		if declared == nil {
			declared = llvm.LLVMAddFunction(l.module, "llvm.trap", made)
		}
		_ = llvm.LLVMBuildCall2(l.builder, made, declared, nil, 0, "")
		return nil
	case MemoryBuiltinExpr:
		return llvm_memory_builtin(l, data)
	case BitBuiltinExpr:
		return llvm_bit_builtin(l, data)
	case ComplexExpr:
		return llvm_complex_make(l, llvm_value(l, data.real), llvm_value(l, data.imaginary), l.c.ast.nodes[node].type)
	case AllocaExpr:
		return llvm_alloca(l, data)
	case CompoundLiteral:
		address := llvm_compound_literal(l, node, data)
		if type_is_array(&l.c.pool.types, l.c.ast.nodes[node].type) {
			return address
		}
		return llvm_load(l, address, l.c.ast.nodes[node].type)
	}
	codegen_error(l.c, node, "this expression is not supported by the LLVM backend yet")
	return nil
}

// llvm_literal_type is the type of a constant expression, which is an int when
// the checker left it untyped.
llvm_literal_type :: proc(l: ^Llvm, node: NodeId) -> TypeId {
	type_id := l.c.ast.nodes[node].type
	if type_id == TYPE_NONE {
		return TYPE_INT
	}
	return type_id
}

// llvm_address builds the address of an object. The result points at the object
// itself, so an array's address is the address of its first element.
llvm_address :: proc(l: ^Llvm, node: NodeId) -> llvm.LLVMValueRef {
	#partial switch data in l.c.ast.nodes[node].data {
	case IdentExpr:
		return llvm_ident_address(l, node, data)
	case IndexExpr:
		return llvm_index_address(l, node, data)
	case MemberExpr:
		return llvm_member_address(l, node, data)
	case UnaryExpr:
		if data.op == .Deref {
			return llvm_value(l, data.operand)
		}
	case ParenExpr:
		return llvm_address(l, data.inner)
	case StringLiteral:
		return llvm_string_address(l, data)
	case CompoundLiteral:
		return llvm_compound_literal(l, node, data)
	}
	// An expression that is not an object, like a call that hands back a struct,
	// is given a slot to live in, and the address of that slot is its address.
	return llvm_spill(l, node)
}

// llvm_bit_builtin is one of the bit builtins, which LLVM has an intrinsic for:
// the operand is brought to the width the name asks for and the intrinsic gives the
// answer (7.1.4p1).
@(private = "file")
llvm_bit_builtin :: proc(l: ^Llvm, expression: BitBuiltinExpr) -> llvm.LLVMValueRef {
	word := llvm_int_type(l, u64(expression.width))
	operand_type := TYPE_UINT
	if expression.width == 8 {
		operand_type = TYPE_ULLONG
	} else if expression.width == 2 {
		operand_type = TYPE_USHORT
	}
	value := llvm_convert(l, llvm_value(l, expression.operand), l.c.ast.nodes[expression.operand].type, operand_type)
	name: cstring
	switch expression.kind {
	case .Bswap:
		name = clone_cstring(expression.width == 2 ? "llvm.bswap.i16" : expression.width == 4 ? "llvm.bswap.i32" : "llvm.bswap.i64")
	case .Clz:
		name = clone_cstring(expression.width == 8 ? "llvm.ctlz.i64" : "llvm.ctlz.i32")
	case .Ctz:
		name = clone_cstring(expression.width == 8 ? "llvm.cttz.i64" : "llvm.cttz.i32")
	case .Popcount:
		name = clone_cstring(expression.width == 8 ? "llvm.ctpop.i64" : "llvm.ctpop.i32")
	case .Ffs:
		// ffs is one more than the count of trailing zeros, and zero for a zero
		// argument: the intrinsic is asked for the zero case rather than guessing
		// (7.1.4p1).
		count := llvm_intrinsic_call(l, expression.width == 8 ? "llvm.cttz.i64" : "llvm.cttz.i32", word, value, .Defined)
		plus_one := llvm.LLVMBuildAdd(l.builder, count, llvm.LLVMConstInt(word, 1, 0), "")
		// ffs of zero is zero, and the count of a zero is the width of the word.
		zero := llvm.LLVMConstInt(word, 0, 0)
		is_zero := llvm.LLVMBuildICmp(l.builder, .EQ, value, zero, "")
		return llvm.LLVMBuildSelect(l.builder, is_zero, zero, plus_one, "")
	}
	zero_flag := ZeroFlag.None
	if expression.kind == .Clz || expression.kind == .Ctz {
		// C leaves the count of a zero undefined, which is what a poison value says.
		zero_flag = .Poison
	}
	result := llvm_intrinsic_call(l, name, word, value, zero_flag)
	if expression.kind == .Bswap {
		return result
	}
	// The count is a number of bits, which is an int.
	return llvm_convert(l, result, operand_type, TYPE_INT)
}

// llvm_strlen counts the characters before the null that ends a string. LLVM has no
// intrinsic for it, so the count is a loop over the bytes (7.24.6.3).
@(private = "file")
llvm_strlen :: proc(l: ^Llvm, expression: StrlenExpr) -> llvm.LLVMValueRef {
	word := llvm_type(l, TYPE_ULONG)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm_value(l, expression.string)
	count := llvm.LLVMBuildAlloca(l.builder, word, "strlen.count")
	llvm.LLVMBuildStore(l.builder, llvm.LLVMConstInt(word, 0, 0), count)
	loop := llvm_new_block(l, "strlen.loop")
	done := llvm_new_block(l, "strlen.done")
	llvm.LLVMBuildBr(l.builder, loop)
	llvm.LLVMPositionBuilderAtEnd(l.builder, loop)
	index := llvm.LLVMBuildLoad2(l.builder, word, count, "")
	indices := [1]llvm.LLVMValueRef{index}
	at := llvm.LLVMBuildGEP2(l.builder, byte, pointer, raw_data(indices[:]), 1, "")
	character := llvm.LLVMBuildLoad2(l.builder, byte, at, "")
	at_end := llvm.LLVMBuildICmp(l.builder, .EQ, character, llvm.LLVMConstInt(byte, 0, 0), "")
	// The count goes up only when the character is not the null that ends the
	// string, so the last count is the length.
	next := llvm.LLVMBuildAdd(l.builder, index, llvm.LLVMConstInt(word, 1, 0), "")
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildSelect(l.builder, at_end, index, next, ""), count)
	llvm.LLVMBuildCondBr(l.builder, at_end, done, loop)
	llvm.LLVMPositionBuilderAtEnd(l.builder, done)
	return llvm.LLVMBuildLoad2(l.builder, word, count, "")
}

// llvm_memory_builtin is one of the copies a header asks the compiler for, which
// LLVM has an intrinsic for: the value is the address of the object written
// (7.24.1).
@(private = "file")
llvm_memory_builtin :: proc(l: ^Llvm, expression: MemoryBuiltinExpr) -> llvm.LLVMValueRef {
	to := llvm_value(l, expression.to)
	from := llvm_value(l, expression.from)
	count := llvm_convert(l, llvm_value(l, expression.count), l.c.ast.nodes[expression.count].type, TYPE_ULLONG)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	flag := llvm.LLVMConstInt(llvm.LLVMIntTypeInContext(l.ctx, 1), 0, 0)
	name: cstring
	params := make([dynamic]llvm.LLVMTypeRef, 0, 4, context.temp_allocator)
	args := make([dynamic]llvm.LLVMValueRef, 0, 4, context.temp_allocator)
	switch expression.kind {
	case .Memcpy, .Memmove:
		name = clone_cstring(expression.kind == .Memcpy ? "llvm.memcpy.p0.p0.i64" : "llvm.memmove.p0.p0.i64")
		append(&params, pointer)
		append(&params, pointer)
		append(&params, llvm.LLVMInt64TypeInContext(l.ctx))
		append(&params, llvm.LLVMIntTypeInContext(l.ctx, 1))
		append(&args, to)
		append(&args, from)
		append(&args, count)
		append(&args, flag)
	case .Memset:
		name = clone_cstring("llvm.memset.p0.i64")
		append(&params, pointer)
		append(&params, byte)
		append(&params, llvm.LLVMInt64TypeInContext(l.ctx))
		append(&params, llvm.LLVMIntTypeInContext(l.ctx, 1))
		append(&args, to)
		append(&args, llvm_convert(l, from, l.c.ast.nodes[expression.from].type, TYPE_UCHAR))
		append(&args, count)
		append(&args, flag)
	}
	made := llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), raw_data(params[:]), u32(len(params)), 0)
	declared := llvm.LLVMGetNamedFunction(l.module, name)
	if declared == nil {
		declared = llvm.LLVMAddFunction(l.module, name, made)
	}
	_ = llvm.LLVMBuildCall2(l.builder, made, declared, raw_data(args[:]), u32(len(args)), "")
	return to
}

// ZeroFlag is what an intrinsic that counts bits is told about a zero argument:
// ctlz and cttz take that flag, bswap and ctpop take none.
ZeroFlag :: enum {
	None,
	Poison, // the count of a zero is undefined, which is what C says of it
	Defined, // the count of a zero is a number, which is what ffs needs
}

// llvm_intrinsic_call calls one of LLVM's own functions, declaring it with the name
// LLVM knows it by.
@(private = "file")
llvm_intrinsic_call :: proc(l: ^Llvm, name: cstring, word: llvm.LLVMTypeRef, value: llvm.LLVMValueRef, zero_flag: ZeroFlag) -> llvm.LLVMValueRef {
	params := make([dynamic]llvm.LLVMTypeRef, 0, 2, context.temp_allocator)
	append(&params, word)
	if zero_flag != .None {
		append(&params, llvm.LLVMIntTypeInContext(l.ctx, 1))
	}
	made := llvm.LLVMFunctionType(word, raw_data(params[:]), u32(len(params)), 0)
	declared := llvm.LLVMGetNamedFunction(l.module, name)
	if declared == nil {
		declared = llvm.LLVMAddFunction(l.module, name, made)
	}
	args := make([dynamic]llvm.LLVMValueRef, 0, 2, context.temp_allocator)
	append(&args, value)
	if zero_flag != .None {
		append(&args, llvm.LLVMConstInt(llvm.LLVMIntTypeInContext(l.ctx, 1), zero_flag == .Poison ? 1 : 0, 0))
	}
	return llvm.LLVMBuildCall2(l.builder, made, declared, raw_data(args[:]), u32(len(args)), "")
}

// llvm_alloca makes room for an object whose size is only known while the program
// runs: LLVM's own alloca lowers the stack pointer, and the room lasts until the
// function returns, which is what __builtin_alloca promises (7.22.3).
@(private = "file")
llvm_alloca :: proc(l: ^Llvm, expression: AllocaExpr) -> llvm.LLVMValueRef {
	size := llvm_value(l, expression.size)
	return llvm.LLVMBuildArrayAlloca(l.builder, llvm.LLVMInt8TypeInContext(l.ctx), size, "alloca")
}

// llvm_spill stores the value of an expression in a slot of its own and returns
// the address of the slot.
llvm_spill :: proc(l: ^Llvm, node: NodeId) -> llvm.LLVMValueRef {
	value := llvm_value(l, node)
	if value == nil {
		return nil
	}
	slot := llvm_temporary(l, l.c.ast.nodes[node].type)
	llvm.LLVMBuildStore(l.builder, value, slot)
	return slot
}

// llvm_temporary makes a slot for a value that has to live in memory, like the
// result of a call that hands back an aggregate.
llvm_temporary :: proc(l: ^Llvm, type_id: TypeId) -> llvm.LLVMValueRef {
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), "temp")
	return slot
}

// llvm_load reads the object at address, which has the C type type_id.
llvm_load :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	if address == nil || type_id == TYPE_NONE {
		return nil
	}
	if type_is_array(&l.c.pool.types, type_id) {
		return address
	}
	return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), address, "")
}

// llvm_store writes value to the object at address.
llvm_store :: proc(l: ^Llvm, address: llvm.LLVMValueRef, value: llvm.LLVMValueRef, type_id: TypeId) {
	if address == nil || value == nil {
		return
	}
	llvm.LLVMBuildStore(l.builder, value, address)
}

// llvm_ident_address is where a name lives: the slot of a local, the object a
// global variable is, the characters of a string literal, or the function
// itself.
llvm_ident_address :: proc(l: ^Llvm, node: NodeId, expression: IdentExpr) -> llvm.LLVMValueRef {
	symbol := l.c.ast.nodes[node].symbol
	if symbol != NO_SYMBOL {
		if l.c.sema.symbols[symbol].function_name {
			// __func__ is the name of the function as a string in the module, with no
			// object of its own (6.4.2.2).
			return llvm_string_address(l, StringLiteral{value = pool_string(l.c.pool, l.c.sema.symbols[symbol].link_name)})
		}
		if slot, ok := l.values[symbol]; ok {
			return slot
		}
		if l.c.sema.symbols[symbol].kind == .Function {
			return llvm_function_value(l, symbol)
		}
	}
	if made, ok := l.globals[expression.name]; ok {
		return made
	}
	// A name nothing declared: a global variable another translation unit has, or
	// a function the program calls without declaring it.
	return llvm_undeclared(l, node, expression.name)
}

// llvm_ident_value is the value of a name: what its slot holds, or the object
// itself for an array or a function.
llvm_ident_value :: proc(l: ^Llvm, node: NodeId, expression: IdentExpr) -> llvm.LLVMValueRef {
	type_id := l.c.ast.nodes[node].type
	if symbol := l.c.ast.nodes[node].symbol; symbol != NO_SYMBOL {
		if l.c.sema.symbols[symbol].function_name {
			// __func__ is the name of the function as a string in the module
			// (6.4.2.2).
			return llvm_string_address(l, StringLiteral{value = pool_string(l.c.pool, l.c.sema.symbols[symbol].link_name)})
		}
		if l.c.sema.symbols[symbol].kind == .Enumerator {
			return llvm.LLVMConstInt(llvm_type(l, type_id), u64(l.c.sema.symbols[symbol].value), 1)
		}
		if l.c.sema.symbols[symbol].kind == .Function {
			return llvm_function_value(l, symbol)
		}
	}
	address := llvm_ident_address(l, node, expression)
	if type_is_array(&l.c.pool.types, type_id) {
		return address
	}
	return llvm_load(l, address, type_id)
}

// llvm_function_value is the address of a function, declaring it in the module
// the first time it is named.
llvm_function_value :: proc(l: ^Llvm, symbol: SymbolId) -> llvm.LLVMValueRef {
	name := llvm_name(l, symbol)
	made := llvm.LLVMGetNamedFunction(l.module, clone_cstring(name))
	if made == nil {
		made = llvm.LLVMAddFunction(l.module, clone_cstring(name), llvm_type(l, l.c.sema.symbols[symbol].type))
	}
	l.globals[name] = made
	return made
}

// llvm_undeclared is a name the program uses without declaring it, like a
// function of the C library it was linked with. Its type is what the use gives
// it: a function of the type it is called with.
llvm_undeclared :: proc(l: ^Llvm, node: NodeId, name: string) -> llvm.LLVMValueRef {
	type_id := l.c.ast.nodes[node].type
	if type_id == TYPE_NONE {
		codegen_error(l.c, node, "'%s' is not declared", name)
		return nil
	}
	c_name := strings.clone_to_cstring(name, context.temp_allocator)
	if function, is_function := types_get(&l.c.pool.types, type_strip_atomic(&l.c.pool.types, type_id)).data.(FunctionType); is_function {
		made := llvm.LLVMAddFunction(l.module, c_name, llvm_type(l, types_intern(&l.c.pool.types, function)))
		l.globals[name] = made
		return made
	}
	made := llvm.LLVMAddGlobal(l.module, llvm_type(l, type_id), c_name)
	l.globals[name] = made
	return made
}

// llvm_string_address makes a string literal a global array of characters, once
// per distinct text, and returns its address.

llvm_string_address :: proc(l: ^Llvm, expression: StringLiteral) -> llvm.LLVMValueRef {
	if made, ok := l.strings[expression.value]; ok {
		return made
	}
	data := llvm.LLVMConstStringInContext(l.ctx, clone_cstring(expression.value), u32(len(expression.value)), 0)
	global := llvm.LLVMAddGlobal(l.module, llvm.LLVMTypeOf(data), ".str")
	llvm.LLVMSetInitializer(global, data)
	llvm.LLVMSetGlobalConstant(global, 1)
	llvm.LLVMSetLinkage(global, .Private)
	llvm.LLVMSetAlignment(global, 1)
	l.strings[expression.value] = global
	return global
}

// llvm_float_literal is the value of a floating point constant. A literal
// written with an f suffix is a float, so it is rounded to that precision.
llvm_float_literal :: proc(l: ^Llvm, node: NodeId, literal: FloatLiteral) -> llvm.LLVMValueRef {
	value, ok := float_literal_value(literal)
	if !ok {
		// The error is recorded; the value carries on as zero so that the rest of
		// the expression still has an operand to build with.
		codegen_error(l.c, node, "cannot read the floating point constant %s", literal.text)
		value = 0
	}
	type_id := llvm_literal_type(l, node)
	// An imaginary constant is a complex value whose real part is zero and whose
	// imaginary part is the number the constant spells (6.4.4.2p4).
	if literal.imaginary {
		types := &l.c.pool.types
		if _, is_complex := types_get(types, type_id).data.(ComplexType); is_complex {
			element := llvm_type(l, x86_complex_element(types, type_id))
			if type_size(types, x86_complex_element(types, type_id)) == 4 {
				value = f64(f32(value))
			}
			members := [2]llvm.LLVMValueRef{llvm.LLVMConstReal(element, 0), llvm.LLVMConstReal(element, value)}
			return llvm.LLVMConstStructInContext(l.ctx, raw_data(members[:]), 2, 0)
		}
	}
	if type_size(&l.c.pool.types, type_id) == 4 {
		value = f64(f32(value))
	}
	return llvm.LLVMConstReal(llvm_type(l, type_id), value)
}
