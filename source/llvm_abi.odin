package main

import "llvm"

// How a function hands an aggregate over, on the LLVM backend (System V ABI,
// x86-64, 3.2.3 and 3.5.7). LLVM's own lowering of a struct value does not follow
// the C ABI: it spreads a struct of three longs over three integer registers where
// the ABI puts it in memory, so every aggregate argument and every aggregate a
// function hands back is coerced here, the way a C front end coerces one before it
// writes the call.

// LlvmAbiParam is how one parameter of a C function arrives: as itself, as one value
// per eightbyte of an aggregate of two eightbytes or less, or as a pointer to a copy
// of an aggregate that is bigger than that, which the callee owns.
LlvmAbiParam :: struct {
	type_id:  TypeId,
	memory:   bool,
	count:    int,
	floating: [2]bool,
}

// llvm_abi_param describes one parameter or argument of a C type.
llvm_abi_param :: proc(l: ^Llvm, type_id: TypeId) -> LlvmAbiParam {
	types := &l.c.pool.types
	value := type_strip_atomic(types, type_id)
	_, is_record := types_get(types, value).data.(RecordType)
	if !is_record && !x86_is_complex(types, value) {
		return LlvmAbiParam{type_id = type_id}
	}
	floating: [2]bool
	count := va_arg_eightbytes(types, value, &floating)
	if count < 0 {
		return LlvmAbiParam{type_id = value, memory = true}
	}
	return LlvmAbiParam{type_id = value, count = count, floating = floating}
}

// LlvmAbiRegisters is how many of the registers an argument can arrive in are
// still free: six integer ones and eight vector ones (3.2.3).
LlvmAbiRegisters :: struct {
	integers: int,
	floats:   int,
}

// llvm_abi_registers is where the count of the registers of a parameter list
// starts. A result that comes back through a pointer takes the first integer one.
llvm_abi_registers :: proc(result_memory: bool) -> LlvmAbiRegisters {
	return LlvmAbiRegisters{integers = result_memory ? 5 : 6, floats = 8}
}

// llvm_abi_take describes one parameter of a list and takes the registers it needs
// from what is left. An aggregate of two eightbytes or less arrives in registers
// only when every eightbyte of it has one of its class free: one that would
// straddle the last register and the area of the call goes into the area whole,
// which is what gcc does and what a callee built by gcc reads (3.2.3). A value of
// one class of its own past the last register goes into the area by itself, which
// is LLVM's own business.
llvm_abi_take :: proc(l: ^Llvm, type_id: TypeId, registers: ^LlvmAbiRegisters) -> LlvmAbiParam {
	param := llvm_abi_param(l, type_id)
	if param.memory {
		return param
	}
	if param.count == 0 {
		types := &l.c.pool.types
		if float, is_float := types_get(types, types_unqualified(types, type_strip_atomic(types, type_id))).data.(FloatType); is_float {
			// A long double is class X87, which goes in the area of the call.
			if float.kind != .LongDouble && registers.floats > 0 {
				registers.floats -= 1
			}
			return param
		}
		if registers.integers > 0 {
			registers.integers -= 1
		}
		return param
	}
	integers, floats := 0, 0
	for k in 0 ..< param.count {
		if param.floating[k] {
			floats += 1
		} else {
			integers += 1
		}
	}
	if integers > registers.integers || floats > registers.floats {
		return LlvmAbiParam{type_id = param.type_id, memory = true}
	}
	registers.integers -= integers
	registers.floats -= floats
	return param
}

// llvm_abi_types adds the LLVM type of each value the ABI hands over for one
// parameter.
llvm_abi_types :: proc(l: ^Llvm, param: LlvmAbiParam, out: ^[dynamic]llvm.LLVMTypeRef) {
	if param.memory {
		append(out, llvm.LLVMPointerTypeInContext(l.ctx, 0))
		return
	}
	if param.count == 0 {
		append(out, llvm_type(l, param.type_id))
		return
	}
	for k in 0 ..< param.count {
		if param.floating[k] {
			append(out, llvm.LLVMDoubleTypeInContext(l.ctx))
			continue
		}
		append(out, llvm.LLVMInt64TypeInContext(l.ctx))
	}
}

// llvm_abi_count is how many LLVM values one parameter takes.
llvm_abi_count :: proc(param: LlvmAbiParam) -> int {
	if param.memory {
		return 1
	}
	return max(param.count, 1)
}

// llvm_abi_argument hands one argument over the way its parameter says: an aggregate
// of two eightbytes or less as one value per eightbyte, and a bigger one as a copy in
// the area of the call. It says whether it did anything, and the copy it made when
// the argument has to be marked with byval.
llvm_abi_argument :: proc(l: ^Llvm, value: llvm.LLVMValueRef, param: LlvmAbiParam, values: ^[dynamic]llvm.LLVMValueRef) -> (copied: bool, ok: bool) {
	if param.memory {
		llvm_abi_copy(l, value, param.type_id, values)
		return true, true
	}
	if param.count == 0 {
		return false, false
	}
	llvm_abi_eightbytes(l, value, param, values)
	return false, true
}

// llvm_abi_copy writes an aggregate to an object of its own and hands over the
// address of that object, which the byval attribute tells LLVM to copy into the area
// of the call.
llvm_abi_copy :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId, values: ^[dynamic]llvm.LLVMValueRef) {
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("argument"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	append(values, llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring("")))
}

// llvm_abi_eightbytes hands an aggregate over as one value per eightbyte, an integer
// one as an i64 and a floating point one as a double, in the order the ABI puts them
// in registers.
llvm_abi_eightbytes :: proc(l: ^Llvm, value: llvm.LLVMValueRef, param: LlvmAbiParam, values: ^[dynamic]llvm.LLVMValueRef) {
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, param.type_id), clone_cstring("argument"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	for k in 0 ..< param.count {
		at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
		eightbyte := llvm.LLVMBuildBitCast(l.builder, place, pointer, clone_cstring(""))
		if param.floating[k] {
			append(values, llvm.LLVMBuildLoad2(l.builder, llvm.LLVMDoubleTypeInContext(l.ctx), eightbyte, clone_cstring("")))
			continue
		}
		append(values, llvm.LLVMBuildLoad2(l.builder, i64, eightbyte, clone_cstring("")))
	}
}

// llvm_abi_rebuild takes the values a parameter arrived as and gives the callee the
// object they make: the pointer itself for a copy, which the callee owns, and the
// eightbytes stored side by side in a slot of the frame for anything smaller.
llvm_abi_rebuild :: proc(l: ^Llvm, param: LlvmAbiParam, first: u32) -> llvm.LLVMValueRef {
	if param.memory {
		return llvm.LLVMGetParam(l.function, first)
	}
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, param.type_id), clone_cstring("parameter"))
	for k in 0 ..< param.count {
		at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
		eightbyte := llvm.LLVMBuildBitCast(l.builder, place, pointer, clone_cstring(""))
		arrived := llvm.LLVMGetParam(l.function, first + u32(k))
		if param.floating[k] {
			llvm.LLVMBuildStore(l.builder, arrived, llvm.LLVMBuildBitCast(l.builder, eightbyte, pointer, clone_cstring("")))
			continue
		}
		llvm.LLVMBuildStore(l.builder, arrived, llvm.LLVMBuildBitCast(l.builder, eightbyte, pointer, clone_cstring("")))
	}
	return slot
}

// llvm_abi_mark adds the byval attribute to the parameters that are a copy, which
// tells LLVM the pointer is the object the caller made for it.
llvm_abi_mark :: proc(l: ^Llvm, function: llvm.LLVMValueRef, param: LlvmAbiParam, index: u32) {
	if !param.memory {
		return
	}
	kind := llvm.LLVMGetEnumAttributeKindForName(clone_cstring("byval"), 5)
	attribute := llvm.LLVMCreateTypeAttribute(l.ctx, kind, llvm_type(l, param.type_id))
	llvm.LLVMAddAttributeAtIndex(function, index + 1, attribute)
}

// LlvmAbiResult is how a function hands its result back: as itself, as a struct of
// the eightbytes of an aggregate of two eightbytes or less, or through a pointer the
// caller passes, which is where an aggregate bigger than that goes.
LlvmAbiResult :: struct {
	type:     llvm.LLVMTypeRef,
	memory:   bool,
	count:    int,
	floating: [2]bool,
	// Set when the result is one long double, or an aggregate that holds nothing but
	// one: it comes back on the x87 stack, which is a value of its own type here.
	x87:      bool,
}

// llvm_abi_result describes the result of a function of a C type.
llvm_abi_result :: proc(l: ^Llvm, type_id: TypeId) -> LlvmAbiResult {
	types := &l.c.pool.types
	if type_id == TYPE_VOID || type_id == TYPE_NONE {
		return LlvmAbiResult{type = llvm.LLVMVoidTypeInContext(l.ctx)}
	}
	value := type_strip_atomic(types, type_id)
	_, is_record := types_get(types, value).data.(RecordType)
	if !is_record && !x86_is_complex(types, value) {
		return LlvmAbiResult{type = llvm_type(l, type_id)}
	}
	// An aggregate that holds nothing but a long double is class X87, which comes
	// back on the x87 stack rather than in registers or through a pointer (3.2.3).
	if x86_x87_leaf(types, value) {
		return LlvmAbiResult{type = llvm.LLVMX86FP80TypeInContext(l.ctx), x87 = true}
	}
	floating: [2]bool
	count := va_arg_eightbytes(types, value, &floating)
	if count < 0 {
		return LlvmAbiResult{memory = true}
	}
	// The eightbytes as a struct of their own types: LLVM hands back a struct of one
	// integer and one floating point eightbyte in %rax and %xmm0, which is what the
	// ABI does, where a struct of the C fields comes back somewhere else.
	made := make([]llvm.LLVMTypeRef, count, context.temp_allocator)
	for k in 0 ..< count {
		made[k] = floating[k] ? llvm.LLVMDoubleTypeInContext(l.ctx) : llvm.LLVMInt64TypeInContext(l.ctx)
	}
	if count == 1 {
		return LlvmAbiResult{type = made[0], count = 1, floating = floating}
	}
	return LlvmAbiResult{type = llvm.LLVMStructTypeInContext(l.ctx, raw_data(made), u32(count), 0), count = count, floating = floating}
}

// llvm_abi_result_value turns the value a function handed back into a value of the C
// type: the eightbytes are written side by side and read back as the type.
llvm_abi_result_value :: proc(l: ^Llvm, value: llvm.LLVMValueRef, result: LlvmAbiResult, type_id: TypeId) -> llvm.LLVMValueRef {
	// The long double that came back is the object's first member, so it is stored
	// at the front of an object of the C type and the object is read back whole.
	if result.x87 {
		pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
		slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("result"))
		at := llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring(""))
		llvm.LLVMBuildStore(l.builder, value, at)
		return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), at, clone_cstring(""))
	}
	if result.count == 0 {
		return value
	}
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	slot := llvm.LLVMBuildAlloca(l.builder, result.type, clone_cstring("result"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring("")), clone_cstring(""))
}

// llvm_abi_result_handed is the other way round: the value of a C type as the
// eightbytes the ABI hands back.
llvm_abi_result_handed :: proc(l: ^Llvm, value: llvm.LLVMValueRef, result: LlvmAbiResult, type_id: TypeId) -> llvm.LLVMValueRef {
	// An aggregate that holds nothing but a long double goes back as that long
	// double, which is what the ABI asks for (3.2.3).
	if result.x87 {
		pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
		slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("result"))
		llvm.LLVMBuildStore(l.builder, value, slot)
		at := llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring(""))
		return llvm.LLVMBuildLoad2(l.builder, result.type, at, clone_cstring(""))
	}
	if result.count == 0 {
		return value
	}
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("result"))
	llvm.LLVMBuildStore(l.builder, value, slot)
	made := llvm.LLVMGetUndef(result.type)
	for k in 0 ..< result.count {
		at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
		eightbyte := llvm.LLVMBuildBitCast(l.builder, place, pointer, clone_cstring(""))
		element := result.floating[k] ? llvm.LLVMDoubleTypeInContext(l.ctx) : i64
		loaded := llvm.LLVMBuildLoad2(l.builder, element, eightbyte, clone_cstring(""))
		if result.count == 1 {
			return loaded
		}
		made = llvm.LLVMBuildInsertValue(l.builder, made, loaded, u32(k), clone_cstring(""))
	}
	return made
}

// llvm_abi_store_result copies the value of a return into the object the caller
// pointed at, which is the first parameter of the function.
llvm_abi_store_result :: proc(l: ^Llvm, value: llvm.LLVMValueRef, type_id: TypeId) {
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	source := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("result"))
	llvm.LLVMBuildStore(l.builder, value, source)
	destination := llvm.LLVMGetParam(l.function, 0)
	size := u64(type_size(&l.c.pool.types, type_id))
	// The alignment of both sides is eight bytes, which is what an object on the stack
	// or in the area of a call is promised.
	llvm.LLVMBuildMemCpy(l.builder, destination, 8, llvm.LLVMBuildBitCast(l.builder, source, pointer, clone_cstring("")), 8, llvm.LLVMConstInt(i64, size, 0))
}
