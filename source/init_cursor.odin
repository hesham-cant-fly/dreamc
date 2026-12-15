package main

// Walking an initializer list: where each item goes.
//
// A designator names a place by a chain of steps, and the items after it carry on
// from that place: they fill the rest of the sub-aggregate it named before they go
// on in the one that holds it (6.7.8p17, p20). The place a list has reached is
// therefore a path, not one index, and the checker and both backends walk that path
// from here so that all of them agree on where an item goes.

// INIT_CURSOR_DEPTH is as deep as a path may go. C asks for 127 levels of nested
// braces; a path that goes deeper than this stops the walk rather than running off
// the end of the cursor.
INIT_CURSOR_DEPTH :: 16

// InitCursor is the place in an object the next item of a list fills: the path of
// subobjects from the object itself, each an element index in an array or a member
// index in a record. depth 0 names the object the list initializes.
InitCursor :: struct {
	positions: [INIT_CURSOR_DEPTH]int,
	depth:     int,
	// Set once the walk has gone past the last place of the object.
	done:      bool,
}

// InitWalk is what walking a list needs: the tree, the types, and the checker,
// which works out the value of a designator's index.
InitWalk :: struct {
	ast:  ^Ast,
	pool: ^Pool,
	sema: ^Sema,
}

// init_type is the type a walk looks at, with its qualifiers and its atomic
// qualifier taken off.
init_type :: proc(w: InitWalk, type_id: TypeId) -> ^Type {
	types := &w.pool.types
	return types_get(types, types_unqualified(types, type_strip_atomic(types, type_id)))
}

// init_is_aggregate says whether a type is an array or a record, which is what a
// list can fill and what braces can be left off of (6.7.8p20).
init_is_aggregate :: proc(w: InitWalk, type_id: TypeId) -> bool {
	#partial switch _ in init_type(w, type_id).data {
	case ArrayType, RecordType:
		return true
	}
	return false
}

// init_is_char_array says whether a type is an array whose elements are one byte
// wide, which is what a string literal fills (6.7.8p14).
init_is_char_array :: proc(w: InitWalk, type_id: TypeId) -> bool {
	array, is_array := init_type(w, type_id).data.(ArrayType)
	return is_array && type_size(&w.pool.types, array.element) == 1
}

// init_field_index is the position of a named member among the fields of a record,
// or -1 when the record has no member of that name.
init_field_index :: proc(w: InitWalk, record: RecordType, name: string) -> int {
	key := pool_intern_string(w.pool, name)
	for field, index in types_fields(&w.pool.types, record) {
		if field.name == key {
			return index
		}
	}
	return -1
}

// init_field_designate places a member designator in the cursor and says the type of
// the place it names. A member with no name of its own is walked through, because
// the names inside it belong to the record that holds it (6.7.2.1p13), so one
// designator can stand for more than one step of the path.
init_field_designate :: proc(w: InitWalk, record: RecordType, name: string, cursor: ^InitCursor) -> (TypeId, bool) {
	types := &w.pool.types
	key := pool_intern_string(w.pool, name)
	for field, index in types_fields(types, record) {
		if cursor.depth >= INIT_CURSOR_DEPTH {
			return TYPE_NONE, false
		}
		if field.name == key {
			cursor.positions[cursor.depth] = index
			cursor.depth += 1
			return field.type, true
		}
		inner, is_record := types_get(types, type_strip_atomic(types, field.type)).data.(RecordType)
		if field.name != NULL_STRING || !is_record {
			continue
		}
		cursor.positions[cursor.depth] = index
		cursor.depth += 1
		if found, ok := init_field_designate(w, inner, name, cursor); ok {
			return found, true
		}
		cursor.depth -= 1
	}
	return TYPE_NONE, false
}

// init_cursor_start is where the first item of a list goes: the first subobject of
// the object, or the object itself when it is not an aggregate.
init_cursor_start :: proc(w: InitWalk, type_id: TypeId) -> InitCursor {
	cursor := InitCursor{}
	if init_is_aggregate(w, type_id) {
		cursor.positions[0] = 0
		cursor.depth = 1
	}
	return cursor
}

// init_cursor_bit_field is the bit-field the walk's last step names, when that
// step is a member of a record that is one. Such a place is not written over: it
// has a bit offset and a width inside a storage unit that other fields share
// (6.7.2.1), so the caller writes the bits rather than the bytes.
init_cursor_bit_field :: proc(w: InitWalk, type_id: TypeId, cursor: InitCursor) -> (bits: BitField, field_type: TypeId, ok: bool) {
	types := &w.pool.types
	if cursor.depth <= 0 || cursor.depth > INIT_CURSOR_DEPTH {
		return {}, TYPE_NONE, false
	}
	// Walk down to the record that holds the last step.
	current := type_id
	for level in 0 ..< cursor.depth - 1 {
		index := cursor.positions[level]
		#partial switch data in init_type(w, current).data {
		case ArrayType:
			current = data.element
		case RecordType:
			fields := types_fields(types, data)
			if index < 0 || index >= len(fields) {
				return {}, TYPE_NONE, false
			}
			current = fields[index].type
		case:
			return {}, TYPE_NONE, false
		}
	}
	record, is_record := init_type(w, current).data.(RecordType)
	if !is_record {
		return {}, TYPE_NONE, false
	}
	index := cursor.positions[cursor.depth - 1]
	fields := types_fields(types, record)
	if index < 0 || index >= len(fields) || fields[index].bit_width < 0 {
		return {}, TYPE_NONE, false
	}
	return bit_field_layout(types, record, index), fields[index].type, true
}

// init_cursor_place is the type the cursor names and its byte offset from the start
// of the object the list initializes.
init_cursor_place :: proc(w: InitWalk, type_id: TypeId, cursor: InitCursor) -> (TypeId, u64) {
	types := &w.pool.types
	current := type_id
	offset: u64 = 0
	for level in 0 ..< min(cursor.depth, INIT_CURSOR_DEPTH) {
		index := cursor.positions[level]
		found := init_type(w, current)
		#partial switch data in found.data {
		case ArrayType:
			offset += u64(index) * type_size(types, data.element)
			current = data.element
		case RecordType:
			fields := types_fields(types, data)
			if index < 0 || index >= len(fields) {
				return current, offset
			}
			offset += field_offset(types, data, index)
			current = fields[index].type
		case:
			return current, offset
		}
	}
	return current, offset
}

// init_cursor_holder is the type of the aggregate that holds the position at a
// level: the object itself for level 0, and the subobject the path named so far
// after that.
init_cursor_holder :: proc(w: InitWalk, type_id: TypeId, cursor: InitCursor, level: int) -> (TypeId, bool) {
	types := &w.pool.types
	current := type_id
	for at in 0 ..< level {
		index := cursor.positions[at]
		found := init_type(w, current)
		#partial switch data in found.data {
		case ArrayType:
			current = data.element
		case RecordType:
			fields := types_fields(types, data)
			if index < 0 || index >= len(fields) {
				return TYPE_NONE, false
			}
			current = fields[index].type
		case:
			return TYPE_NONE, false
		}
	}
	return current, true
}

// init_cursor_count is how many subobjects the aggregate at a level holds, or -1
// when it has no fixed number, as an array whose length comes from the list.
init_cursor_count :: proc(w: InitWalk, type_id: TypeId, cursor: InitCursor, level: int) -> int {
	holder, ok := init_cursor_holder(w, type_id, cursor, level)
	if !ok {
		return 0
	}
	found := init_type(w, holder)
	#partial switch data in found.data {
	case ArrayType:
		if data.kind != .Fixed {
			return -1
		}
		return int(data.count)
	case RecordType:
		return len(types_fields(&w.pool.types, data))
	}
	return 0
}

// init_cursor_designate moves the cursor to the place a designator chain names,
// starting from the object the list initializes. It says whether the chain names a
// place: a chain that names nothing leaves the cursor where it was, and the checker
// has already reported it (6.7.8p6).
init_cursor_designate :: proc(w: InitWalk, type_id: TypeId, designators: List, cursor: ^InitCursor) -> bool {
	types := &w.pool.types
	current := type_id
	next := InitCursor{}
	for designator in ast_list(w.ast, designators) {
		if next.depth >= INIT_CURSOR_DEPTH {
			return false
		}
		#partial switch data in w.ast.nodes[designator].data {
		case FieldDesignator:
			record, is_record := init_type(w, current).data.(RecordType)
			if !is_record {
				return false
			}
			field_type, found := init_field_designate(w, record, data.name, &next)
			if !found {
				return false
			}
			current = field_type
		case IndexDesignator:
			array, is_array := init_type(w, current).data.(ArrayType)
			if !is_array {
				return false
			}
			value, ok := sema_constant(w.sema, data.index)
			if !ok || value < 0 {
				return false
			}
			next.positions[next.depth] = int(value)
			next.depth += 1
			current = array.element
		case:
			return false
		}
	}
	cursor^ = next
	return true
}

// init_cursor_descend takes the cursor to the first leaf of the place it names,
// which is where a value goes when the braces of a nested aggregate are left out
// (6.7.8p20).
init_cursor_descend :: proc(w: InitWalk, type_id: TypeId, cursor: ^InitCursor) {
	current, _ := init_cursor_place(w, type_id, cursor^)
	for cursor.depth < INIT_CURSOR_DEPTH {
		found := init_type(w, current)
		#partial switch data in found.data {
		case ArrayType:
			cursor.positions[cursor.depth] = 0
			cursor.depth += 1
			current = data.element
		case RecordType:
			fields := types_fields(&w.pool.types, data)
			if len(fields) == 0 {
				return
			}
			cursor.positions[cursor.depth] = 0
			cursor.depth += 1
			current = fields[0].type
		case:
			return
		}
	}
}

// init_cursor_advance moves the cursor past the place it just filled: the next
// subobject at the deepest level that has one, and past the end of the object when
// none of them has one (6.7.8p17).
init_cursor_advance :: proc(w: InitWalk, type_id: TypeId, cursor: ^InitCursor) {
	for cursor.depth > 0 {
		level := cursor.depth - 1
		count := init_cursor_count(w, type_id, cursor^, level)
		if count < 0 || cursor.positions[level] + 1 < count {
			cursor.positions[level] += 1
			cursor.depth = level + 1
			return
		}
		cursor.depth = level
	}
	cursor.done = true
}

// init_item_whole says whether a value fills the whole place it goes to rather than
// the first leaf of it: a braced list fills a sub-aggregate, and a string literal
// fills an array of char (6.7.8p14, p20).
init_item_whole :: proc(w: InitWalk, value: NodeId, place: TypeId) -> bool {
	if _, is_list := w.ast.nodes[value].data.(InitList); is_list {
		return true
	}
	if _, is_string := w.ast.nodes[value].data.(StringLiteral); is_string {
		return init_is_char_array(w, place)
	}
	// A value of the place's own type fills the whole place: a call that hands back
	// a struct, or a compound literal of an aggregate type, is that value, and the
	// braces around the sub-object it fills are not needed (6.7.8p13).
	value_type := w.ast.nodes[value].type
	if value_type == TYPE_NONE {
		return false
	}
	types := &w.pool.types
	return types_unqualified(types, type_strip_atomic(types, value_type)) ==
		types_unqualified(types, type_strip_atomic(types, place))
}

// init_same_type says whether two types are the same once the qualifiers and the
// atomic qualifier are taken off: a value of the place's own type fills the whole
// place (6.7.8p13).
init_same_type :: proc(w: InitWalk, a, b: TypeId) -> bool {
	if a == TYPE_NONE || b == TYPE_NONE {
		return false
	}
	types := &w.pool.types
	return types_unqualified(types, type_strip_atomic(types, a)) ==
		types_unqualified(types, type_strip_atomic(types, b))
}

// init_has_designators says whether any item of a list carries a designator.
init_has_designators :: proc(w: InitWalk, init: InitList) -> bool {
	for item in ast_list(w.ast, init.items) {
		if len(ast_list(w.ast, w.ast.nodes[item].data.(InitItem).designators)) > 0 {
			return true
		}
	}
	return false
}

// init_braced_string is the string literal of a list that holds one and nothing
// else, which fills an array of char whole as the literal alone does (6.7.8p14).
init_braced_string :: proc(w: InitWalk, init: InitList) -> (value: NodeId, ok: bool) {
	items := ast_list(w.ast, init.items)
	if len(items) != 1 {
		return NULL_NODE, false
	}
	item := w.ast.nodes[items[0]].data.(InitItem)
	if len(ast_list(w.ast, item.designators)) != 0 {
		return NULL_NODE, false
	}
	_, is_string := w.ast.nodes[item.value].data.(StringLiteral)
	return item.value, is_string
}
