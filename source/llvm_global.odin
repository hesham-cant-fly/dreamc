package main

import "llvm"

// Objects with static storage duration, and the constants they start with: the
// bytes of the image as an integer or a floating point constant, and the
// addresses in it as LLVM's own address constants, which is what makes the
// linker fix them up.

// llvm_alignment is how strictly an object is aligned: the alignment its
// _Alignas asked for when it asked for one, and the one its type needs
// otherwise (6.7.2.1).
llvm_alignment :: proc(l: ^Llvm, symbol: SymbolId, type_id: TypeId) -> u64 {
	return max(l.c.sema.symbols[symbol].alignment, type_align(&l.c.pool.types, type_id))
}

// llvm_global writes one global object: its type, its starting value, and
// whether anything outside this file can see it.
llvm_global :: proc(l: ^Llvm, symbol: SymbolId, specs: DeclSpecs, init: NodeId) {
	symbol_data := l.c.sema.symbols[symbol]
	if symbol_data.kind == .Function || specs.storage == .Typedef {
		return
	}
	name := llvm_name(l, symbol)
	type_id := symbol_data.type
	if existing, ok := l.globals[name]; ok {
		// A declaration may repeat another one, and the one that gives the object
		// its value is the one that writes it (6.9.2).
		if init != NULL_NODE {
			llvm.LLVMSetInitializer(existing, llvm_constant_initializer(l, type_id, init))
			llvm.LLVMSetAlignment(existing, u32(max(llvm_alignment(l, symbol, type_id), 1)))
		} else if specs.storage != .Extern && llvm.LLVMIsDeclaration(existing) != 0 {
			// A tentative definition writes the object here, zeroed, unless another
			// declaration already gave it a value (6.9.2p2).
			llvm.LLVMSetInitializer(existing, llvm.LLVMConstNull(llvm_type(l, type_id)))
			llvm.LLVMSetAlignment(existing, u32(max(llvm_alignment(l, symbol, type_id), 1)))
		}
		return
	}
	// An extern declaration without an initializer only promises that another file
	// has the object, so this one writes nothing for it (6.9.2p2). The module still
	// declares the name, because a use of it is a reference, and a thread-local
	// object is reached through the thread pointer while a plain one is not.
	if specs.storage == .Extern && init == NULL_NODE {
		global := llvm.LLVMAddGlobal(l.module, llvm_type(l, type_id), clone_cstring(name))
		if declaration_is_thread_local(specs) {
			llvm.LLVMSetThreadLocal(global, 1)
			llvm.LLVMSetThreadLocalMode(global, .LocalExec)
		}
		l.globals[name] = global
		return
	}
	c_name := clone_cstring(name)
	global := llvm.LLVMAddGlobal(l.module, llvm_type(l, type_id), c_name)
	// The object is registered before its value is worked out, because the value
	// may name the object itself: "static void *self = &self;" is an address
	// constant of the object it starts (6.6p9).
	l.globals[name] = global
	if specs.storage == .Static {
		llvm.LLVMSetLinkage(global, .Internal)
	}
	// A thread-local object is found through the thread pointer, the way the ABI
	// looks one up, so that code another compiler built reaches the same object: the
	// local exec model is a distance the linker works out from the end of the block.
	if declaration_is_thread_local(specs) {
		llvm.LLVMSetThreadLocal(global, 1)
		llvm.LLVMSetThreadLocalMode(global, .LocalExec)
	}
	llvm.LLVMSetAlignment(global, u32(max(llvm_alignment(l, symbol, type_id), 1)))
	llvm.LLVMSetInitializer(global, llvm_constant_initializer(l, type_id, init))
}

// llvm_image_value writes one value into an image: the bytes of an integer or a
// floating point constant, or the address of an object.
llvm_image_value :: proc(l: ^Llvm, image: ^Image, type_id: TypeId, offset: u64, node: NodeId) {
	types := &l.c.pool.types
	if llvm_is_pointer(types, type_id) {
		constant, ok := llvm_address_constant(l, node)
		if !ok {
			codegen_error(l.c, node, "this is not an address the program can start with")
			return
		}
		image.fixups[offset] = constant
		return
	}
	if llvm_is_complex(types, type_id) {
		// A real value gives the real part of a complex object and leaves the
		// imaginary part zero (6.7.8p11).
		value, ok := llvm_float_constant(l, node)
		if !ok {
			codegen_error(l.c, node, "this is not a constant the program can start with")
			return
		}
		element := llvm_complex_element(l, type_id)
		// An imaginary constant fills the imaginary part and leaves the real one at
		// the zero the image already holds (6.4.4.2p4).
		at := offset
		if literal, is_float := l.c.ast.nodes[node].data.(FloatLiteral); is_float && literal.imaginary {
			at = offset + type_size(types, element)
		}
		llvm_image_float_bits(image, type_size(types, element), at, value)
		return
	}
	if llvm_is_float(types, type_id) {
		value, ok := llvm_float_constant(l, node)
		if !ok {
			codegen_error(l.c, node, "this is not a floating point constant")
			return
		}
		llvm_image_float_bits(image, type_size(types, type_id), offset, value)
		return
	}
	value, ok := sema_constant(l.c.sema, node)
	if !ok {
		codegen_error(l.c, node, "this is not a constant the program can start with")
		return
	}
	// A _Bool starts as 0 or 1, whatever value it was written with (6.3.1.2).
	if llvm_bool(types, type_id) {
		value = value == 0 ? 0 : 1
	}
	llvm_image_integer(image, type_size(types, type_id), offset, u64(value))
}

// llvm_is_pointer reports whether a type is a pointer type.
llvm_is_pointer :: proc(types: ^Types, type_id: TypeId) -> bool {
	if type_id == TYPE_NONE {
		return false
	}
	_, ok := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(PointerType)
	return ok
}

// llvm_image_integer writes an integer of size bytes into the image, low byte
// first, which is how the machine reads it back.
llvm_image_integer :: proc(image: ^Image, size: u64, offset: u64, value: u64) {
	for byte in u64(0) ..< size {
		if offset + byte >= u64(len(image.bytes)) {
			return
		}
		image.bytes[offset + byte] = u8(value >> (byte * 8))
	}
}

// llvm_image_read is the integer the image holds at offset, over size bytes.
llvm_image_read :: proc(image: ^Image, offset, size: u64) -> u64 {
	value: u64 = 0
	for byte in u64(0) ..< min(size, 8) {
		if offset + byte >= u64(len(image.bytes)) {
			return value
		}
		value |= u64(image.bytes[offset + byte]) << (byte * 8)
	}
	return value
}

// llvm_address_constant is the address a static initializer names: an object, a
// function, a string literal, or a member or element of one.
llvm_address_constant :: proc(l: ^Llvm, node: NodeId) -> (llvm.LLVMValueRef, bool) {
	#partial switch data in l.c.ast.nodes[node].data {
	case ParenExpr:
		return llvm_address_constant(l, data.inner)
	case CastExpr:
		return llvm_address_constant(l, data.operand)
	case StringLiteral:
		return llvm_string_address(l, data), true
	case IntLiteral:
		if data.value == 0 {
			return llvm.LLVMConstPointerNull(llvm.LLVMPointerTypeInContext(l.ctx, 0)), true
		}
	case IdentExpr:
		return llvm_named_constant(l, node, data)
	case UnaryExpr:
		if data.op == .AddressOf {
			return llvm_object_constant(l, data.operand, 0)
		}
	case MemberExpr:
		return llvm_member_constant(l, node, data)
	case IndexExpr:
		return llvm_index_constant(l, node, data)
	case BinaryExpr:
		return llvm_stepped_address_constant(l, data)
	}
	return nil, false
}

// llvm_stepped_address_constant is an address constant moved along an object by
// an integer constant expression: "values + 1" is the address of the object plus
// as many bytes as one element takes (6.6p9).
llvm_stepped_address_constant :: proc(l: ^Llvm, expression: BinaryExpr) -> (llvm.LLVMValueRef, bool) {
	types := &l.c.pool.types
	if expression.op != .Add && expression.op != .Sub {
		return nil, false
	}
	address_side := expression.left
	integer_side := expression.right
	if !llvm_names_an_object(types, l.c.ast.nodes[expression.left].type) {
		// A sum names its object on either side, but a difference only on the left.
		if expression.op == .Sub || !llvm_names_an_object(types, l.c.ast.nodes[expression.right].type) {
			return nil, false
		}
		address_side = expression.right
		integer_side = expression.left
	}
	steps, ok := sema_constant(l.c.sema, integer_side)
	if !ok {
		return nil, false
	}
	element := llvm_element_type(types, l.c.ast.nodes[address_side].type)
	offset := steps * i64(type_size(types, element))
	if expression.op == .Sub {
		offset = -offset
	}
	return llvm_object_constant(l, address_side, offset)
}

// llvm_names_an_object says whether a type is one whose value is the address of
// an object: a pointer, or an array, which stands for the address of its first
// element.
llvm_names_an_object :: proc(types: ^Types, type_id: TypeId) -> bool {
	return llvm_is_pointer(types, type_id) || type_is_array(types, type_id)
}

// llvm_named_constant is the address of a name: a function, a global variable, or
// a string literal.
llvm_named_constant :: proc(l: ^Llvm, node: NodeId, expression: IdentExpr) -> (llvm.LLVMValueRef, bool) {
	symbol := l.c.ast.nodes[node].symbol
	if symbol != NO_SYMBOL && l.c.sema.symbols[symbol].kind == .Function {
		return llvm_function_value(l, symbol), true
	}
	if made, ok := l.globals[expression.name]; ok {
		return made, true
	}
	if symbol == NO_SYMBOL {
		return nil, false
	}
	// An object with static storage duration declared in a block is written under a
	// name of its own, which is the name its own initializer has to find it by.
	if made, ok := l.globals[pool_string(l.c.pool, l.c.sema.symbols[symbol].link_name)]; ok {
		return made, true
	}
	return nil, false
}

// llvm_object_constant is the address of an object named by an expression, plus
// the bytes to step into it. Only objects that live at a fixed address have one.
llvm_object_constant :: proc(l: ^Llvm, node: NodeId, offset: i64) -> (llvm.LLVMValueRef, bool) {
	#partial switch data in l.c.ast.nodes[node].data {
	case IdentExpr:
		base, ok := llvm_named_constant(l, node, data)
		if !ok {
			return nil, false
		}
		return llvm_step_constant(l, base, offset), true
	case MemberExpr:
		field, field_offset_bytes, ok := llvm_member_field(l, node, data)
		_ = field
		if !ok {
			return nil, false
		}
		return llvm_object_constant(l, data.object, offset + i64(field_offset_bytes))
	case IndexExpr:
		array, is_array := types_get(&l.c.pool.types, types_unqualified(&l.c.pool.types, l.c.ast.nodes[data.array].type)).data.(ArrayType)
		if !is_array {
			return nil, false
		}
		index, constant := sema_constant(l.c.sema, data.index)
		if !constant {
			return nil, false
		}
		step := i64(u64(index) * type_size(&l.c.pool.types, array.element))
		return llvm_object_constant(l, data.array, offset + step)
	case StringLiteral:
		return llvm_step_constant(l, llvm_string_address(l, data), offset), true
	case ParenExpr:
		return llvm_object_constant(l, data.inner, offset)
	case UnaryExpr:
		if data.op == .Deref {
			return llvm_address_constant(l, data.operand)
		}
		if data.op == .AddressOf {
			// The address of an object, stepped by the bytes the caller wants to move
			// into it: "&values[4] - 3" is one address constant (6.6p9).
			base, ok := llvm_address_constant(l, data.operand)
			if !ok {
				return nil, false
			}
			return llvm_step_constant(l, base, offset), true
		}
	}
	return nil, false
}

// llvm_step_constant steps an address constant by a number of bytes.
llvm_step_constant :: proc(l: ^Llvm, base: llvm.LLVMValueRef, offset: i64) -> llvm.LLVMValueRef {
	if offset == 0 {
		return base
	}
	index := llvm.LLVMConstInt(llvm_type(l, TYPE_LLONG), u64(offset), 1)
	indices := [1]llvm.LLVMValueRef{index}
	return llvm.LLVMConstGEP2(llvm_int_type(l, 1), base, raw_data(indices[:]), 1)
}

// llvm_member_constant is the address of a member of an object with static
// storage duration.
llvm_member_constant :: proc(l: ^Llvm, node: NodeId, expression: MemberExpr) -> (llvm.LLVMValueRef, bool) {
	_, at, ok := llvm_member_field(l, node, expression)
	if !ok {
		return nil, false
	}
	return llvm_object_constant(l, expression.object, i64(at))
}

// llvm_index_constant is the address of an element of an array with static
// storage duration.
llvm_index_constant :: proc(l: ^Llvm, node: NodeId, expression: IndexExpr) -> (llvm.LLVMValueRef, bool) {
	array, is_array := types_get(&l.c.pool.types, types_unqualified(&l.c.pool.types, l.c.ast.nodes[expression.array].type)).data.(ArrayType)
	if !is_array {
		return nil, false
	}
	index, constant := sema_constant(l.c.sema, expression.index)
	if !constant {
		return nil, false
	}
	step := i64(u64(index) * type_size(&l.c.pool.types, array.element))
	return llvm_object_constant(l, expression.array, step)
}

// llvm_float_constant is the value of a floating point constant expression.
llvm_float_constant :: proc(l: ^Llvm, node: NodeId) -> (value: f64, ok: bool) {
	#partial switch data in l.c.ast.nodes[node].data {
	case FloatLiteral:
		return number_parse_float(data.text)
	case IntLiteral:
		return f64(data.value), true
	case ParenExpr:
		return llvm_float_constant(l, data.inner)
	case UnaryExpr:
		inner, found := llvm_float_constant(l, data.operand)
		if !found {
			return 0, false
		}
		if data.op == .Minus {
			return -inner, true
		}
		return inner, true
	case CastExpr:
		if inner, found := llvm_float_constant(l, data.operand); found {
			return inner, true
		}
		if integer, found := sema_constant(l.c.sema, data.operand); found {
			return f64(integer), true
		}
	}
	if integer, found := sema_constant(l.c.sema, node); found {
		return f64(integer), true
	}
	return 0, false
}

// llvm_image_float writes a floating point constant into the image as the bytes
// the machine reads it back from.
llvm_image_float_bits :: proc(image: ^Image, size: u64, offset: u64, value: f64) {
	if size == 4 {
		llvm_image_integer(image, 4, offset, u64(transmute(u32)f32(value)))
		return
	}
	llvm_image_integer(image, 8, offset, transmute(u64)value)
}
