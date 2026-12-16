package main

import "llvm"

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
	ctx:     llvm.LLVMContextRef,
	module:  llvm.LLVMModuleRef,
	builder: llvm.LLVMBuilderRef,
	machine: llvm.LLVMTargetMachineRef,
	data:    llvm.LLVMTargetDataRef,
	// The LLVM type of each C type, made once.
	types: map[TypeId]llvm.LLVMTypeRef,
	// Where each local object lives: the alloca of its slot.
	values: map[SymbolId]llvm.LLVMValueRef,
	// The named objects of the file: global variables and functions.
	globals: map[string]llvm.LLVMValueRef,
	// The string literals of the file, by their text, as a global array of
	// characters.
	strings: map[string]llvm.LLVMValueRef,
	// The floating point constants of the file, by their bits.
	floats: map[u64]llvm.LLVMValueRef,
	// The type the function being built hands back, and how the ABI hands it over.
	result_type: TypeId,
	result:      LlvmAbiResult,
	// The function being built, and the block its return goes to.
	function: llvm.LLVMValueRef,
	return_block: llvm.LLVMBasicBlockRef,
	// The entry block of the function being built, which every slot a temporary
	// needs is made in, and the first instruction of it: a slot made where the
	// temporary is used would be made again on every pass through a loop.
	entry:       llvm.LLVMBasicBlockRef,
	alloca_mark: llvm.LLVMValueRef,
	// What break and continue branch to, innermost last.
	breaks:    [dynamic]llvm.LLVMBasicBlockRef,
	continues: [dynamic]llvm.LLVMBasicBlockRef,
	// The block of each label of the function being built, by name, and the
	// block each case and default of the switch being built starts.
	labels:      map[string]llvm.LLVMBasicBlockRef,
	case_blocks: map[NodeId]llvm.LLVMBasicBlockRef,
	// The block a case falls through to, which is the next label of its switch.
	case_next: map[NodeId]llvm.LLVMBasicBlockRef,
	// The byte size of each variable length array, which sizeof of one needs at
	// run time: the symbol, and the value of its size.
	vla_sizes: map[SymbolId]llvm.LLVMValueRef,
}

// llvm_type is the LLVM type of a C type.
llvm_type :: proc(l: ^Llvm, type_id: TypeId) -> llvm.LLVMTypeRef {
	if type_id == TYPE_NONE {
		return llvm.LLVMVoidTypeInContext(l.ctx)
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
llvm_type_make :: proc(l: ^Llvm, type_id: TypeId) -> llvm.LLVMTypeRef {
	types := &l.c.pool.types
	#partial switch data in types_get(types, types_unqualified(types, type_id)).data {
	case VoidType:
		return llvm.LLVMVoidTypeInContext(l.ctx)
	case BoolType:
		return llvm.LLVMInt8TypeInContext(l.ctx)
	case IntType:
		return llvm_int_type(l, int_type_layout(data).size)
	case FloatType:
		switch data.kind {
		case .Float:
			return llvm.LLVMFloatTypeInContext(l.ctx)
		case .Double:
			return llvm.LLVMDoubleTypeInContext(l.ctx)
		case .LongDouble:
			return llvm.LLVMX86FP80TypeInContext(l.ctx)
		}
	case ComplexType:
		inner := llvm_type(l, types_intern(types, FloatType{kind = data.kind}))
		members := [2]llvm.LLVMTypeRef{inner, inner}
		return llvm.LLVMStructTypeInContext(l.ctx, raw_data(members[:]), 2, 0)
	case PointerType:
		return llvm.LLVMPointerTypeInContext(l.ctx, 0)
	case ArrayType:
		if data.kind == .Variable || llvm_is_vla_type(types, data.element) {
			// A variable length array, or an array of one, is an object the program
			// allocates: what names it is a pointer to its first byte.
			return llvm.LLVMPointerTypeInContext(l.ctx, 0)
		}
		count := data.kind == .Fixed ? data.count : 0
		return llvm.LLVMArrayType2(llvm_type(l, data.element), count)
	case RecordType:
		return llvm_record_type(l, data)
	case EnumeratedType:
		return llvm_type(l, types_enum(types, data).underlying)
	case FunctionType:
		return llvm_function_type(l, data)
	case AtomicOf:
		return llvm_type(l, data.inner)
	}
	return llvm.LLVMVoidTypeInContext(l.ctx)
}

// llvm_int_type is the LLVM integer of a given size in bytes.
llvm_int_type :: proc(l: ^Llvm, size: u64) -> llvm.LLVMTypeRef {
	switch size {
	case 1:
		return llvm.LLVMInt8TypeInContext(l.ctx)
	case 2:
		return llvm.LLVMInt16TypeInContext(l.ctx)
	case 4:
		return llvm.LLVMInt32TypeInContext(l.ctx)
	case:
		// A run of bit-fields can be any number of bytes long, so the rest of the
		// widths come from their bit count.
		return llvm.LLVMIntTypeInContext(l.ctx, u32(size * 8))
	}
}

// llvm_function_type is the LLVM type of a C function type.
llvm_function_type :: proc(l: ^Llvm, data: FunctionType) -> llvm.LLVMTypeRef {
	types := &l.c.pool.types
	params := types_params(types, data)
	made := make([dynamic]llvm.LLVMTypeRef, 0, len(params), context.temp_allocator)
	// An aggregate bigger than two eightbytes comes back through a pointer the
	// caller passes, which is the first parameter (3.2.3).
	result := llvm_abi_result(l, data.result)
	registers := llvm_abi_registers(result.memory)
	for param in params {
		// An aggregate goes over the way the ABI hands one over, which is not how
		// LLVM would pass the struct itself (source/llvm_abi.odin).
		llvm_abi_types(l, llvm_abi_take(l, param, &registers), &made)
	}
	if result.memory {
		first := make([]llvm.LLVMTypeRef, len(made) + 1, context.temp_allocator)
		first[0] = llvm.LLVMPointerTypeInContext(l.ctx, 0)
		copy(first[1:], made[:])
		return llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), raw_data(first), u32(len(first)), data.is_variadic ? 1 : 0)
	}
	return llvm.LLVMFunctionType(result.type, raw_data(made), u32(len(made)), data.is_variadic ? 1 : 0)
}
