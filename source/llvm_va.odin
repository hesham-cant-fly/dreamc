package main

import "llvm"

// The three <stdarg.h> builtins in the LLVM backend. LLVM knows the target's
// va_list layout and the prologue a variadic function needs, so va_start and
// va_end are its own intrinsics and va_arg is one call to the builder.

// llvm_va_intrinsic is the declaration of one of LLVM's va_list intrinsics:
// void (ptr).
llvm_va_intrinsic :: proc(l: ^Llvm, name: string) -> llvm.LLVMValueRef {
	if existing := llvm.LLVMGetNamedFunction(l.module, clone_cstring(name)); existing != nil {
		return existing
	}
	params := [1]llvm.LLVMTypeRef{llvm.LLVMPointerTypeInContext(l.ctx, 0)}
	made := llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), raw_data(params[:]), 1, 0)
	return llvm.LLVMAddFunction(l.module, clone_cstring(name), made)
}

// llvm_va_call carries out va_start or va_end: the va_list is passed by address.
llvm_va_call :: proc(l: ^Llvm, ap: Expr, name: string) -> llvm.LLVMValueRef {
	list := llvm_value(l, ap)
	intrinsic := llvm_va_intrinsic(l, name)
	args := [1]llvm.LLVMValueRef{list}
	llvm.LLVMBuildCall2(l.builder, llvm.LLVMGlobalGetValueType(intrinsic), intrinsic, raw_data(args[:]), 1, clone_cstring(""))
	return nil
}

// llvm_va_start builds __builtin_va_start ( ap, last ).
llvm_va_start :: proc(l: ^Llvm, data: VaStartExpr) {
	llvm_va_call(l, data.ap, "llvm.va_start")
}

// llvm_va_end builds __builtin_va_end ( ap ).
llvm_va_end :: proc(l: ^Llvm, data: VaEndExpr) {
	llvm_va_call(l, data.ap, "llvm.va_end")
}

// llvm_va_arg builds __builtin_va_arg ( ap, type-name ).
llvm_va_arg :: proc(l: ^Llvm, node: NodeId, data: VaArgExpr) -> llvm.LLVMValueRef {
	type_id := l.c.ast.nodes[node].type
	types := &l.c.pool.types
	value := type_strip_atomic(types, type_id)
	_, is_record := types_get(types, value).data.(RecordType)
	list := llvm_value(l, data.ap)
	if is_record || x86_is_complex(types, value) {
		// An aggregate argument is spread over registers and the stack by rules of
		// its own (3.5.7), so its eightbytes are read one by one.
		return llvm_va_arg_aggregate(l, node, list, type_id)
	}
	if x86_is_long_double(types, type_id) {
		// A long double is always handed over on the stack, so it is read from
		// there and the pointer moves on by sixteen bytes, aligned (3.5.7). The
		// builder's own va_arg reads a value that is not where the call put it.
		return llvm_va_arg_long_double(l, list, type_id)
	}
	return llvm.LLVMBuildVAArg(l.builder, list, llvm_type(l, type_id), clone_cstring(""))
}

// llvm_va_arg_long_double reads the next argument as a long double: the third
// field of the va_list is where the arguments that did not fit in registers
// begin, and it is moved past the value that is read.
llvm_va_arg_long_double :: proc(l: ^Llvm, list: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	// The va_list is an array of one struct whose third field, at byte 8, is the
	// pointer to the arguments on the stack.
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	offset := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(l.ctx), 8, 0)}
	slot := llvm.LLVMBuildGEP2(l.builder, byte, list, raw_data(offset[:]), 1, clone_cstring(""))
	area := llvm.LLVMBuildLoad2(l.builder, llvm.LLVMPointerTypeInContext(l.ctx, 0), slot, clone_cstring(""))
	// Sixteen byte alignment, which is what the ABI gives a long double.
	raw := llvm.LLVMBuildPtrToInt(l.builder, area, llvm.LLVMInt64TypeInContext(l.ctx), clone_cstring(""))
	mask := llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(l.ctx), ~u64(15), 0)
	aligned := llvm.LLVMBuildAnd(l.builder, raw, mask, clone_cstring(""))
	at := llvm.LLVMBuildIntToPtr(l.builder, aligned, llvm.LLVMPointerTypeInContext(l.ctx, 0), clone_cstring(""))
	value := llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), at, clone_cstring(""))
	next := llvm.LLVMBuildAdd(l.builder, aligned, llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(l.ctx), 16, 0), clone_cstring(""))
	moved := llvm.LLVMBuildIntToPtr(l.builder, next, llvm.LLVMPointerTypeInContext(l.ctx, 0), clone_cstring(""))
	llvm.LLVMBuildStore(l.builder, moved, slot)
	return value
}

// llvm_va_field is the address of the field of a va_list at a byte offset: two
// 32 bit offsets, then the pointer to the caller's area and the pointer to the
// save area (3.5.7).
llvm_va_field :: proc(l: ^Llvm, list: llvm.LLVMValueRef, offset: int) -> llvm.LLVMValueRef {
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	index := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(llvm.LLVMInt64TypeInContext(l.ctx), u64(offset), 0)}
	return llvm.LLVMBuildGEP2(l.builder, byte, list, raw_data(index[:]), 1, clone_cstring(""))
}

// llvm_va_arg_aggregate reads an aggregate out of a va_list the way the ABI put it
// there: each eightbyte comes from the register save area while the registers of
// its class are left, and from the caller's area after that, where an eightbyte
// that is not an integer register sits sixteen bytes into its slot (3.5.7). The
// eightbytes are copied into an object of the type, which is the value.
llvm_va_arg_aggregate :: proc(l: ^Llvm, node: NodeId, list: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	size := int(type_size(types, type_id))
	rounded := int(align_up(u64(max(size, 1)), 8))
	i1 := llvm.LLVMIntTypeInContext(l.ctx, 1)
	i32 := llvm.LLVMInt32TypeInContext(l.ctx)
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	gp := llvm.LLVMBuildLoad2(l.builder, i32, llvm_va_field(l, list, 0), clone_cstring("gp"))
	fp := llvm.LLVMBuildLoad2(l.builder, i32, llvm_va_field(l, list, 4), clone_cstring("fp"))
	overflow := llvm.LLVMBuildLoad2(l.builder, pointer, llvm_va_field(l, list, 8), clone_cstring("overflow"))
	save := llvm.LLVMBuildLoad2(l.builder, pointer, llvm_va_field(l, list, 16), clone_cstring("save"))
	floating: [2]bool
	count := va_arg_eightbytes(types, type_id, &floating)
	gp_bytes, sse_bytes: int
	if count >= 0 {
		for k in 0 ..< count {
			if floating[k] {
				sse_bytes += 16
			} else {
				gp_bytes += 8
			}
		}
	}
	// The argument is in the registers only when both classes still have room for
	// it and neither of them ran out before it: once one class is exhausted the
	// caller stops using registers altogether (3.5.7).
	fits := llvm.LLVMConstInt(i1, 1, 0)
	if count >= 0 && gp_bytes > 0 {
		needed := llvm.LLVMBuildAdd(l.builder, gp, llvm.LLVMConstInt(i32, u64(gp_bytes), 0), clone_cstring(""))
		room := llvm.LLVMBuildICmp(l.builder, .ULE, needed, llvm.LLVMConstInt(i32, X86_VARARG_FLOAT_BASE, 0), clone_cstring(""))
		fits = llvm.LLVMBuildAnd(l.builder, fits, room, clone_cstring(""))
	}
	if count >= 0 && sse_bytes > 0 {
		needed := llvm.LLVMBuildAdd(l.builder, fp, llvm.LLVMConstInt(i32, u64(sse_bytes), 0), clone_cstring(""))
		room := llvm.LLVMBuildICmp(l.builder, .ULE, needed, llvm.LLVMConstInt(i32, X86_VARARG_SAVE, 0), clone_cstring(""))
		fits = llvm.LLVMBuildAnd(l.builder, fits, room, clone_cstring(""))
		used := llvm.LLVMBuildICmp(l.builder, .ULT, gp, llvm.LLVMConstInt(i32, X86_VARARG_FLOAT_BASE, 0), clone_cstring(""))
		fits = llvm.LLVMBuildAnd(l.builder, fits, used, clone_cstring(""))
	}
	if count >= 0 && gp_bytes > 0 {
		used := llvm.LLVMBuildICmp(l.builder, .ULT, fp, llvm.LLVMConstInt(i32, X86_VARARG_SAVE, 0), clone_cstring(""))
		fits = llvm.LLVMBuildAnd(l.builder, fits, used, clone_cstring(""))
	}
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("va_aggregate"))
	if count < 0 {
		// A bigger aggregate is always in the caller's area, whole.
		destination := llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring(""))
		llvm.LLVMBuildMemCpy(l.builder, destination, llvm.LLVMConstInt(i64, 8, 0), overflow, llvm.LLVMConstInt(i64, 8, 0), llvm.LLVMConstInt(i64, u64(size), 0))
	} else {
		gp64 := llvm.LLVMBuildZExt(l.builder, gp, i64, clone_cstring("gp64"))
		fp64 := llvm.LLVMBuildZExt(l.builder, fp, i64, clone_cstring("fp64"))
		for k in 0 ..< count {
			offset := floating[k] ? fp64 : gp64
			stride := floating[k] ? 16 : 8
			if k > 0 {
				offset = llvm.LLVMBuildAdd(l.builder, offset, llvm.LLVMConstInt(i64, u64(k * stride), 0), clone_cstring(""))
			}
			from_save := llvm.LLVMBuildGEP2(l.builder, byte, save, &offset, 1, clone_cstring(""))
			stack_index := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
			from_overflow := llvm.LLVMBuildGEP2(l.builder, byte, overflow, raw_data(stack_index[:]), 1, clone_cstring(""))
			source := llvm.LLVMBuildSelect(l.builder, fits, from_save, from_overflow, clone_cstring(""))
			loaded := llvm.LLVMBuildLoad2(l.builder, i64, llvm.LLVMBuildBitCast(l.builder, source, llvm.LLVMPointerTypeInContext(l.ctx, 0), clone_cstring("")), clone_cstring(""))
			at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
			place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
			llvm.LLVMBuildStore(l.builder, loaded, llvm.LLVMBuildBitCast(l.builder, place, llvm.LLVMPointerTypeInContext(l.ctx, 0), clone_cstring("")))
		}
	}
	// The offsets move on by the registers the argument used, or, when it came
	// from the caller's area, the area moves on by its size.
	gp_next := llvm.LLVMBuildSelect(l.builder, fits, llvm.LLVMBuildAdd(l.builder, gp, llvm.LLVMConstInt(i32, u64(gp_bytes), 0), clone_cstring("")), gp, clone_cstring(""))
	fp_next := llvm.LLVMBuildSelect(l.builder, fits, llvm.LLVMBuildAdd(l.builder, fp, llvm.LLVMConstInt(i32, u64(sse_bytes), 0), clone_cstring("")), fp, clone_cstring(""))
	llvm.LLVMBuildStore(l.builder, gp_next, llvm_va_field(l, list, 0))
	llvm.LLVMBuildStore(l.builder, fp_next, llvm_va_field(l, list, 4))
	advance := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(rounded), 0)}
	past := llvm.LLVMBuildGEP2(l.builder, byte, overflow, raw_data(advance[:]), 1, clone_cstring(""))
	overflow_next := llvm.LLVMBuildSelect(l.builder, fits, overflow, past, clone_cstring(""))
	llvm.LLVMBuildStore(l.builder, overflow_next, llvm_va_field(l, list, 8))
	return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), slot, clone_cstring("va_value"))
}
