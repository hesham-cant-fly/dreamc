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
	if is_record || x86_is_complex(types, value) {
		// An aggregate argument is spread over registers and the stack by rules of
		// its own (3.5.7), which this does not read yet.
		codegen_error(l.c, node, "va_arg of an aggregate is not supported yet")
		return nil
	}
	list := llvm_value(l, data.ap)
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
