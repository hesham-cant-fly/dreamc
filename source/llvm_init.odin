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
	llvm.LLVMSetInitializer(global, llvm_constant_initializer(l, type_id, init))
	llvm.LLVMSetAlignment(global, u32(max(llvm_alignment(l, symbol, type_id), 1)))
	l.globals[name] = global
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
		llvm_init_list(l, address, type_id, list)
		return
	}
	llvm_init_item(l, address, type_id, init)
}

// llvm_init_list fills an object from a list, following the designators when it
// has any and filling the members in order when it does not.
llvm_init_list :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, init: InitList) {
	if !llvm_init_has_designators(l, init) {
		cursor := 0
		llvm_init_aggregate(l, address, type_id, init, &cursor)
		return
	}
	types := &l.c.pool.types
	index: u64 = 0
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case ArrayType:
		element_size := type_size(types, data.element)
		for item in ast_list(l.c.ast, init.items) {
			item_data := l.c.ast.nodes[item].data.(InitItem)
			if len(ast_list(l.c.ast, item_data.designators)) > 0 {
				element, at := llvm_init_designators(l, item_data.designators, type_id, 0)
				llvm_init_item(l, llvm_byte_offset(l, address, i64(at)), element, item_data.value)
				// The items after a designator carry on from the element it named
				// (6.7.8p17).
				index = llvm_init_designated_index(l, item_data.designators) + 1
				continue
			}
			llvm_init_item(l, llvm_byte_offset(l, address, i64(index * element_size)), data.element, item_data.value)
			index += 1
		}
	case RecordType:
		fields := types_fields(types, data)
		for item in ast_list(l.c.ast, init.items) {
			item_data := l.c.ast.nodes[item].data.(InitItem)
			if len(ast_list(l.c.ast, item_data.designators)) > 0 {
				member, at := llvm_init_designators(l, item_data.designators, type_id, 0)
				llvm_init_item(l, llvm_byte_offset(l, address, i64(at)), member, item_data.value)
				index = u64(llvm_init_designated_field(l, item_data.designators, fields) + 1)
				continue
			}
			if index >= u64(len(fields)) {
				return
			}
			at := field_offset(types, data, int(index))
			llvm_init_item(l, llvm_byte_offset(l, address, i64(at)), fields[index].type, item_data.value)
			index += 1
		}
	case:
		items := ast_list(l.c.ast, init.items)
		if len(items) > 0 {
			llvm_init_item(l, address, type_id, l.c.ast.nodes[items[0]].data.(InitItem).value)
		}
	}
}

// llvm_init_designated_index is the element a designator names, which is where the
// items after it carry on from (6.7.8p17).
llvm_init_designated_index :: proc(l: ^Llvm, designators: List) -> u64 {
	list := ast_list(l.c.ast, designators)
	if len(list) == 0 {
		return 0
	}
	data, is_index := l.c.ast.nodes[list[0]].data.(IndexDesignator)
	if !is_index {
		return 0
	}
	value, ok := sema_constant(l.c.sema, data.index)
	if !ok || value < 0 {
		return 0
	}
	return u64(value)
}

// llvm_init_designated_field is the position of the member a designator names,
// which is where the items after it carry on from (6.7.8p17).
llvm_init_designated_field :: proc(l: ^Llvm, designators: List, fields: []RecordField) -> int {
	list := ast_list(l.c.ast, designators)
	if len(list) == 0 {
		return 0
	}
	data, is_field := l.c.ast.nodes[list[0]].data.(FieldDesignator)
	if !is_field {
		return 0
	}
	key := pool_intern_string(l.c.pool, data.name)
	for field, i in fields {
		if field.name == key {
			return i
		}
	}
	return 0
}

// llvm_init_designators follows the designators of an initializer item to the
// place it fills: the type of the last one and its byte offset from the start of
// the object (6.7.8).
llvm_init_designators :: proc(l: ^Llvm, designators: List, type_id: TypeId, offset: u64) -> (TypeId, u64) {
	types := &l.c.pool.types
	current := type_id
	at := offset
	for designator in ast_list(l.c.ast, designators) {
		#partial switch data in l.c.ast.nodes[designator].data {
		case FieldDesignator:
			record, ok := types_get(types, types_unqualified(types, current)).data.(RecordType)
			if !ok {
				return current, at
			}
			index := llvm_named_field_index(l, record, data.name)
			if index < 0 {
				return current, at
			}
			at += field_offset(types, record, index)
			current = types_fields(types, record)[index].type
		case IndexDesignator:
			array, ok := types_get(types, types_unqualified(types, current)).data.(ArrayType)
			if !ok {
				return current, at
			}
			index, constant := sema_constant(l.c.sema, data.index)
			if !constant || index < 0 {
				return current, at
			}
			at += u64(index) * type_size(types, array.element)
			current = array.element
		}
	}
	return current, at
}

// llvm_named_field_index is the position of a named member among the fields of a
// record, or -1 when there is none.
llvm_named_field_index :: proc(l: ^Llvm, record: RecordType, name: string) -> int {
	key := pool_intern_string(l.c.pool, name)
	for field, index in types_fields(&l.c.pool.types, record) {
		if field.name == key {
			return index
		}
	}
	return -1
}

// llvm_init_has_designators says whether any item of a list carries a designator.
llvm_init_has_designators :: proc(l: ^Llvm, init: InitList) -> bool {
	for item in ast_list(l.c.ast, init.items) {
		if len(ast_list(l.c.ast, l.c.ast.nodes[item].data.(InitItem).designators)) > 0 {
			return true
		}
	}
	return false
}

// llvm_init_aggregate fills an aggregate from a list, taking as many items as it
// needs and leaving the cursor after the last one it used, so that a list without
// braces for a nested aggregate takes the items it needs and the next member
// takes the ones after them.
llvm_init_aggregate :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, init: InitList, cursor: ^int) {
	types := &l.c.pool.types
	items := ast_list(l.c.ast, init.items)
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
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
			at := llvm_byte_offset(l, address, i64(index * element_size))
			llvm_init_element(l, at, data.element, init, cursor)
		}
	case RecordType:
		for field, index in types_fields(types, data) {
			if cursor^ >= len(items) {
				return
			}
			at := llvm_byte_offset(l, address, i64(field_offset(types, data, index)))
			llvm_init_element(l, at, field.type, init, cursor)
		}
	case:
		// A scalar in braces: int x = {1};
		if cursor^ < len(items) {
			llvm_init_item(l, address, type_id, l.c.ast.nodes[items[cursor^]].data.(InitItem).value)
			cursor^ += 1
		}
	}
}

// llvm_init_element fills one member or element from the next item of the list.
llvm_init_element :: proc(l: ^Llvm, address: llvm.LLVMValueRef, type_id: TypeId, init: InitList, cursor: ^int) {
	items := ast_list(l.c.ast, init.items)
	value := l.c.ast.nodes[items[cursor^]].data.(InitItem).value
	if list, is_list := l.c.ast.nodes[value].data.(InitList); is_list {
		cursor^ += 1
		llvm_init_list(l, address, type_id, list)
		return
	}
	// A string literal fills an array of char whole, even with the braces left off
	// (6.7.8p14, p20).
	if _, is_string := l.c.ast.nodes[value].data.(StringLiteral); is_string && llvm_is_char_array(l, type_id) {
		cursor^ += 1
		llvm_init_item(l, address, type_id, value)
		return
	}
	// Braces left out of a nested aggregate: the items of the list fill it in
	// order, so it takes as many as it needs from where the cursor is (6.7.8p20).
	if llvm_is_aggregate_type(l, type_id) {
		llvm_init_aggregate(l, address, type_id, init, cursor)
		return
	}
	cursor^ += 1
	llvm_init_item(l, address, type_id, value)
}

// llvm_is_aggregate_type reports whether a type is an aggregate: an array, a
// struct or a union.
llvm_is_aggregate_type :: proc(l: ^Llvm, type_id: TypeId) -> bool {
	types := &l.c.pool.types
	_, is_array := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(ArrayType)
	return is_array || llvm_is_record(types, type_id)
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
