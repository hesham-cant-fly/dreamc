package main

import "llvm"

// Initializers and local declarations. An object is initialized where it lives:
// the initializer is walked with the address of the object, and every value is
// stored at the place the type's layout gives it. A list that leaves braces out
// of a nested aggregate is filled in order, as 6.7.8 asks, and a designator says
// where its value goes.

// llvm_local_declaration gives each object of a declaration its slot and its
// initial value.
llvm_local_declaration :: proc(l: ^Llvm, declaration: Declaration) {
	for item in ast_list(l.c.ast, declaration.items) {
		init_declarator := l.c.ast.nodes[item].data.(InitDeclarator)
		symbol := llvm_symbol_of(l, init_declarator.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		if l.c.sema.symbols[symbol].kind == .Function {
			// A function declared inside a block names a function the module has
			// already, or one another file has: there is no object to make (6.2.2p4).
			continue
		}
		type_id := l.c.sema.symbols[symbol].type
		if bound := llvm_vla_bound(l, init_declarator.declarator); bound != NULL_NODE {
			llvm_declare_vla(l, symbol, type_id, bound)
			continue
		}
		if l.c.sema.symbols[symbol].block_static {
			// An object with static storage duration declared in a block is a global
			// of the module, under the name the checker gave it (6.2.4p3).
			l.values[symbol] = llvm_block_static(l, symbol, type_id, init_declarator.init)
			continue
		}
		if l.c.sema.symbols[symbol].static_storage {
			// An extern declaration in a block names the object at file scope, which
			// is already a global of the module (6.2.2p4).
			continue
		}
		slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), "")
		llvm.LLVMSetAlignment(slot, u32(max(llvm_alignment(l, symbol, type_id), 1)))
		l.values[symbol] = slot
		if init_declarator.init == NULL_NODE {
			continue
		}
		llvm_initialize(l, slot, type_id, init_declarator.init)
	}
}

// llvm_block_static makes the global an object with static storage duration
// declared in a block is emitted as: internal to the module, under a name of its
// own, with the value its initializer gives it.
llvm_block_static :: proc(l: ^Llvm, symbol: SymbolId, type_id: TypeId, init: NodeId) -> llvm.LLVMValueRef {
	name := pool_string(l.c.pool, l.c.sema.symbols[symbol].link_name)
	global := llvm.LLVMAddGlobal(l.module, llvm_type(l, type_id), clone_cstring(name))
	llvm.LLVMSetLinkage(global, .Internal)
	llvm.LLVMSetAlignment(global, u32(max(llvm_alignment(l, symbol, type_id), 1)))
	// The object is registered before its value is worked out, so that a value
	// naming the object itself, like "static void *self = &self;", finds it.
	l.globals[name] = global
	llvm.LLVMSetInitializer(global, llvm_constant_initializer(l, type_id, init))
	return global
}

// llvm_declare_vla allocates a variable length array, whose length is only known
// while the function runs. The count is kept as well, since sizeof of the array
// needs it (6.5.3.4).
llvm_declare_vla :: proc(l: ^Llvm, symbol: SymbolId, type_id: TypeId, bound: NodeId) {
	// The object takes as many bytes as its type works out to, which for an array
	// of arrays is every bound multiplied together.
	_ = bound
	size := llvm_type_size(l, type_id)
	slot := llvm.LLVMBuildArrayAlloca(l.builder, llvm_int_type(l, 1), size, "")
	l.values[symbol] = slot
	l.vla_sizes[symbol] = size
}

// llvm_compound_literal makes a compound literal an object of its own, in a slot
// of the function, filled from its initializer.
llvm_compound_literal :: proc(l: ^Llvm, node: NodeId, literal: CompoundLiteral) -> llvm.LLVMValueRef {
	type_id := l.c.ast.nodes[node].type
	if type_id == TYPE_NONE {
		type_id = sema_type_name_type(l.c.sema, literal.type)
	}
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), "literal")
	llvm_initialize(l, slot, type_id, literal.init)
	return slot
}

// llvm_vla_bound is the expression that gives the length of a variable length
// array in a declarator, or NULL_NODE when the object is not one.
llvm_vla_bound :: proc(l: ^Llvm, declarator: NodeId) -> NodeId {
	if declarator == NULL_NODE {
		return NULL_NODE
	}
	direct := l.c.ast.nodes[declarator].data.(Declarator).direct
	for direct != NULL_NODE {
		#partial switch data in l.c.ast.nodes[direct].data {
		case ArrayDeclarator:
			if data.size != NULL_NODE && data.is_star == false {
				if _, constant := sema_constant(l.c.sema, data.size); !constant {
					return data.size
				}
			}
			direct = data.element
		case ParenDeclarator:
			direct = data.inner
		case FuncDeclarator:
			direct = data.result
		case:
			return NULL_NODE
		}
	}
	return NULL_NODE
}

// llvm_initialize stores the initial value of an object at its address.
llvm_initialize :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, init: NodeId) {
	if literal, is_literal := l.c.ast.nodes[init].data.(StringLiteral); is_literal && llvm_is_char_array(l, type_id) {
		llvm_init_string(l, address, type_id, literal)
		return
	}
	if list, is_list := l.c.ast.nodes[init].data.(InitList); is_list {
		// A list that holds one string literal fills an array of char, as the
		// literal alone does (6.7.8p14).
		if literal, is_string := llvm_braced_string(l, list); is_string && llvm_is_char_array(l, type_id) {
			llvm_init_string(l, address, type_id, literal)
			return
		}
		// The members the list does not name are zero, the way they are in an object
		// with static storage duration (6.7.8p21), so the object is cleared first.
		llvm_zero_object(l, address, type_id)
		llvm_init_list(l, address, type_id, list)
		return
	}
	llvm_init_item(l, address, type_id, init)
}

// llvm_zero_object writes zeroes over an object at the given address.
@(private = "file")
llvm_zero_object :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId) {
	size := type_size(&l.c.pool.types, type_id)
	if size <= 0 {
		return
	}
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	zeroes := llvm.LLVMConstNull(llvm.LLVMArrayType2(llvm.LLVMInt8TypeInContext(l.ctx), u64(size)))
	store := llvm.LLVMBuildStore(l.builder, zeroes, llvm.LLVMBuildBitCast(l.builder, address, pointer, ""))
	_ = store
}

// llvm_init_list fills an object from a list: each item goes to the place the walk
// has reached, which follows the designators and the members in order (6.7.8).
llvm_init_list :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, init: InitList) {
	w := InitWalk{ast = l.c.ast, pool = l.c.pool, sema = l.c.sema}
	// A list that holds one string literal fills an array of char, as the literal
	// alone does (6.7.8p14).
	if literal, is_string := llvm_braced_string(l, init); is_string && init_is_char_array(w, type_id) {
		llvm_init_string(l, address, type_id, literal)
		return
	}
	cursor := init_cursor_start(w, type_id)
	for item in ast_list(l.c.ast, init.items) {
		item_data := l.c.ast.nodes[item].data.(InitItem)
		if len(ast_list(l.c.ast, item_data.designators)) > 0 {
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
			llvm_init_bit_field(l, item_data.value, field_type, llvm_byte_offset(l, address, i64(at)), bits)
		} else {
			llvm_init_item(l, llvm_byte_offset(l, address, i64(at)), place, item_data.value)
		}
		init_cursor_advance(w, type_id, &cursor)
	}
}

// llvm_init_bit_field writes one bit-field of an object being initialized: the
// storage unit is read, the field's bits are replaced, and the unit is written
// back, so the fields that share it keep their own bits (6.7.2.1).
llvm_init_bit_field :: proc(l: ^Llvm, value: NodeId, field_type: TypeId, address: llvm.LLVMValueRef, bits: BitField) {
	types := &l.c.pool.types
	place := BitFieldPlace {
		unit_size  = bits.span_start + bits.span_size,
		bit_offset = bits.bit_offset,
		width      = bits.width,
		signed     = llvm_signed(types, field_type),
	}
	from_type := l.c.ast.nodes[value].type
	if from_type == TYPE_NONE {
		from_type = field_type
	}
	llvm_store_bits_at(l, address, place, field_type, from_type, llvm_value(l, value))
}

// llvm_init_item stores one value at its place in the object.
llvm_init_item :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, value: NodeId) {
	if list, is_list := l.c.ast.nodes[value].data.(InitList); is_list {
		llvm_init_list(l, address, type_id, list)
		return
	}
	if literal, is_literal := l.c.ast.nodes[value].data.(StringLiteral); is_literal && llvm_is_char_array(l, type_id) {
		llvm_init_string(l, address, type_id, literal)
		return
	}
	made := llvm_value(l, value)
	value_type := l.c.ast.nodes[value].type
	if value_type == TYPE_NONE {
		value_type = type_id
	}
	llvm_store(l, address, llvm_convert(l, made, value_type, type_id), type_id)
}

// llvm_init_string writes the characters of a string literal and the zero after
// them into an array of char. An array that is exactly as long as the characters
// has no room for the zero, which is what C says (6.7.8p14).
llvm_init_string :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, literal: StringLiteral) {
	types := &l.c.pool.types
	array := types_get(types, types_unqualified(types, type_id)).data.(ArrayType)
	element_size := type_size(types, array.element)
	count := array.kind == .Fixed ? array.count : u64(len(literal.value) + 1)
	for index in u64(0) ..< count {
		byte: u8 = 0
		if index < u64(len(literal.value)) {
			byte = literal.value[index]
		}
		at := llvm_byte_offset(l, address, i64(index * element_size))
		llvm_store(l, at, llvm.LLVMConstInt(llvm_type(l, array.element), u64(byte), 0), array.element)
	}
}

// llvm_braced_string is the string literal of a list that holds one.
llvm_braced_string :: proc(l: ^Llvm, init: InitList) -> (literal: StringLiteral, ok: bool) {
	items := ast_list(l.c.ast, init.items)
	if len(items) != 1 {
		return {}, false
	}
	item := l.c.ast.nodes[items[0]].data.(InitItem)
	if len(ast_list(l.c.ast, item.designators)) != 0 {
		return {}, false
	}
	literal, ok = l.c.ast.nodes[item.value].data.(StringLiteral)
	return literal, ok
}

// llvm_is_char_array reports whether a type is an array whose elements are one
// byte long, which is what a string literal fills.
llvm_is_char_array :: proc(l: ^Llvm, type_id: TypeId) -> bool {
	types := &l.c.pool.types
	array, is_array := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(ArrayType)
	return is_array && type_size(types, array.element) == 1
}
