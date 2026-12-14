package main

// The LLVM backend: the C types of a checked tree as LLVM types, and the state
// one module is built in.
//
// A C object type becomes the LLVM type of the same layout: an integer of the
// same width, a float of the same kind, a pointer, an array of the element type,
// and a struct whose members sit where the compiler's own layout puts them
// (types_layout.odin), with the gaps written out as padding. The LLVM type of a
// struct therefore has the size and the alignment the C type has, which is what
// makes an object of it a plain alloca and a copy of it a plain load and store.
//
// A union is a struct of one member of the union's alignment, which is what
// gives it that alignment, and padding up to its size. A bit-field's storage
// unit is one integer member of the unit's size, and the field is read and
// written through a shift and a mask.

Llvm :: struct {
	c:       ^Codegen,
	ctx:     LLVMContextRef,
	module:  LLVMModuleRef,
	builder: LLVMBuilderRef,
	machine: LLVMTargetMachineRef,
	data:    LLVMTargetDataRef,
	// The LLVM type of each C type, made once.
	types: map[TypeId]LLVMTypeRef,
	// Where each local object lives: the alloca of its slot.
	values: map[SymbolId]LLVMValueRef,
	// The named objects of the file: global variables and functions.
	globals: map[string]LLVMValueRef,
	// The string literals of the file, by their text, as a global array of
	// characters.
	strings: map[string]LLVMValueRef,
	// The floating point constants of the file, by their bits.
	floats: map[u64]LLVMValueRef,
	// The type the function being built hands back.
	result_type: TypeId,
	// The function being built, and the block its return goes to.
	function: LLVMValueRef,
	return_block: LLVMBasicBlockRef,
	// What break and continue branch to, innermost last.
	breaks:    [dynamic]LLVMBasicBlockRef,
	continues: [dynamic]LLVMBasicBlockRef,
	// The block of each label of the function being built, by name, and the
	// block each case and default of the switch being built starts.
	labels:      map[string]LLVMBasicBlockRef,
	case_blocks: map[NodeId]LLVMBasicBlockRef,
	// The block a case falls through to, which is the next label of its switch.
	case_next: map[NodeId]LLVMBasicBlockRef,
	// The byte size of each variable length array, which sizeof of one needs at
	// run time: the symbol, and the value of its size.
	vla_sizes: map[SymbolId]LLVMValueRef,
}

// llvm_type is the LLVM type of a C type.
llvm_type :: proc(l: ^Llvm, type_id: TypeId) -> LLVMTypeRef {
	if type_id == TYPE_NONE {
		return LLVMVoidTypeInContext(l.ctx)
	}
	if made, ok := l.types[type_id]; ok {
		return made
	}
	made := llvm_type_make(l, type_id)
	l.types[type_id] = made
	return made
}

// llvm_type_make builds the LLVM type of a C type the first time it is asked
// for. It is recorded before a record's members are built, so a struct that
// points at itself does not recurse: a pointer is the same type whatever it
// points at.
llvm_type_make :: proc(l: ^Llvm, type_id: TypeId) -> LLVMTypeRef {
	types := &l.c.pool.types
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case VoidType:
		return LLVMVoidTypeInContext(l.ctx)
	case BoolType:
		return LLVMInt8TypeInContext(l.ctx)
	case IntType:
		return llvm_int_type(l, int_type_layout(data).size)
	case FloatType:
		switch data.kind {
		case .Float:
			return LLVMFloatTypeInContext(l.ctx)
		case .Double:
			return LLVMDoubleTypeInContext(l.ctx)
		case .LongDouble:
			return LLVMX86FP80TypeInContext(l.ctx)
		}
	case ComplexType:
		inner := llvm_type(l, types_intern(types, FloatType{kind = data.kind}))
		members := [2]LLVMTypeRef{inner, inner}
		return LLVMStructTypeInContext(l.ctx, raw_data(members[:]), 2, 0)
	case PointerType:
		return LLVMPointerTypeInContext(l.ctx, 0)
	case ArrayType:
		if data.kind == .Variable || llvm_is_vla_type(types, data.element) {
			// A variable length array, or an array of one, is an object the program
			// allocates: what names it is a pointer to its first byte.
			return LLVMPointerTypeInContext(l.ctx, 0)
		}
		count := data.kind == .Fixed ? data.count : 0
		return LLVMArrayType2(llvm_type(l, data.element), count)
	case RecordType:
		return llvm_record_type(l, data)
	case EnumeratedType:
		return llvm_type(l, types_enum(types, data).underlying)
	case FunctionType:
		return llvm_function_type(l, data)
	case AtomicOf:
		return llvm_type(l, data.inner)
	}
	return LLVMVoidTypeInContext(l.ctx)
}

// llvm_int_type is the LLVM integer of a given size in bytes.
llvm_int_type :: proc(l: ^Llvm, size: u64) -> LLVMTypeRef {
	switch size {
	case 1:
		return LLVMInt8TypeInContext(l.ctx)
	case 2:
		return LLVMInt16TypeInContext(l.ctx)
	case 4:
		return LLVMInt32TypeInContext(l.ctx)
	case:
		return LLVMInt64TypeInContext(l.ctx)
	}
}

// llvm_function_type is the LLVM type of a C function type.
llvm_function_type :: proc(l: ^Llvm, data: FunctionType) -> LLVMTypeRef {
	types := &l.c.pool.types
	params := types_params(types, data)
	made := make([]LLVMTypeRef, len(params), context.temp_allocator)
	for param, i in params {
		made[i] = llvm_type(l, param)
	}
	result := data.result == TYPE_VOID ? LLVMVoidTypeInContext(l.ctx) : llvm_type(l, data.result)
	return LLVMFunctionType(result, raw_data(made), u32(len(made)), data.is_variadic ? 1 : 0)
}
