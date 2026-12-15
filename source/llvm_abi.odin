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
