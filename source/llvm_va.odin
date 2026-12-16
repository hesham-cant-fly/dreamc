package main

import "core:fmt"
import "llvm"

// The three <stdarg.h> builtins in the LLVM backend. LLVM knows the target's
// va_list layout and the prologue a variadic function needs, so va_start and
// va_end are its own intrinsics and va_arg is one call to the builder.

// DREAMC_LLVM_VA_PTR is true when the LLVM the compiler is built against names the
// va_list intrinsics after the type of the argument they take. build.odin asks
// llvm-config for the version and sets it from LLVM 19 on, where the intrinsics
// were made generic.
DREAMC_LLVM_VA_PTR :: #config(DREAMC_LLVM_VA_PTR, false)

// llvm_va_name is what this LLVM calls one of the va_list intrinsics: the bare name
// before LLVM 19, and the name carrying the type of the argument after it, since a
// module that still uses the bare name does not verify there.
llvm_va_name :: proc(base: string) -> string {
	when DREAMC_LLVM_VA_PTR {
		return fmt.tprintf("%s.p0", base)
	}
	return base
}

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
	llvm_va_call(l, data.ap, llvm_va_name("llvm.va_start"))
}

// llvm_va_end builds __builtin_va_end ( ap ).
llvm_va_end :: proc(l: ^Llvm, data: VaEndExpr) {
	llvm_va_call(l, data.ap, llvm_va_name("llvm.va_end"))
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
		return llvm_va_arg_aggregate(l, list, type_id)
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
	// Sixteen byte alignment, which is what the ABI gives a long double: the
	// pointer is moved up to the next boundary, not down to the last one, which
	// would read the end of the argument before it.
	raw := llvm.LLVMBuildPtrToInt(l.builder, area, llvm.LLVMInt64TypeInContext(l.ctx), clone_cstring(""))
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	up := llvm.LLVMBuildAdd(l.builder, raw, llvm.LLVMConstInt(i64, 15, 0), clone_cstring(""))
	mask := llvm.LLVMConstInt(i64, ~u64(15), 0)
	aligned := llvm.LLVMBuildAnd(l.builder, up, mask, clone_cstring(""))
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

// LlvmVaList is a va_list as the ABI lays it out: how far into the integer and the
// vector registers the next argument is, and the two pointers the third and the
// fourth fields hold (3.5.7).
LlvmVaList :: struct {
	list:     llvm.LLVMValueRef,
	gp:       llvm.LLVMValueRef,
	fp:       llvm.LLVMValueRef,
	overflow: llvm.LLVMValueRef,
	save:     llvm.LLVMValueRef,
}

// llvm_va_list_reads reads the four fields of a va_list.
llvm_va_list_reads :: proc(l: ^Llvm, list: llvm.LLVMValueRef) -> LlvmVaList {
	i32 := llvm.LLVMInt32TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	return LlvmVaList {
		list = list,
		gp = llvm.LLVMBuildLoad2(l.builder, i32, llvm_va_field(l, list, 0), clone_cstring("gp")),
		fp = llvm.LLVMBuildLoad2(l.builder, i32, llvm_va_field(l, list, 4), clone_cstring("fp")),
		overflow = llvm.LLVMBuildLoad2(l.builder, pointer, llvm_va_field(l, list, 8), clone_cstring("overflow")),
		save = llvm.LLVMBuildLoad2(l.builder, pointer, llvm_va_field(l, list, 16), clone_cstring("save")),
	}
}

// llvm_va_room says whether an offset into the register save area has room for
// this many more bytes of its class.
llvm_va_room :: proc(l: ^Llvm, offset: llvm.LLVMValueRef, bytes, limit: int) -> llvm.LLVMValueRef {
	i32 := llvm.LLVMInt32TypeInContext(l.ctx)
	needed := llvm.LLVMBuildAdd(l.builder, offset, llvm.LLVMConstInt(i32, u64(bytes), 0), clone_cstring(""))
	return llvm.LLVMBuildICmp(l.builder, .ULE, needed, llvm.LLVMConstInt(i32, u64(limit), 0), clone_cstring(""))
}

// llvm_va_registers_hold is the condition under which an argument of this shape is
// in the registers: both classes still have room for it, and neither of them ran
// out before it, since once one class is exhausted the caller stops using
// registers altogether (3.5.7).
llvm_va_registers_hold :: proc(l: ^Llvm, state: LlvmVaList, gp_bytes, sse_bytes: int) -> llvm.LLVMValueRef {
	i32 := llvm.LLVMInt32TypeInContext(l.ctx)
	fits := llvm.LLVMConstInt(llvm.LLVMIntTypeInContext(l.ctx, 1), 1, 0)
	if gp_bytes > 0 {
		room := llvm_va_room(l, state.gp, gp_bytes, X86_VARARG_FLOAT_BASE)
		fits = llvm.LLVMBuildAnd(l.builder, fits, room, clone_cstring(""))
	}
	if sse_bytes > 0 {
		room := llvm_va_room(l, state.fp, sse_bytes, X86_VARARG_SAVE)
		fits = llvm.LLVMBuildAnd(l.builder, fits, room, clone_cstring(""))
	}
	return fits
}

// va_arg_class_bytes is how many bytes of each register class an aggregate takes:
// eight for an eightbyte of the integer class and sixteen for one of the vector
// class, whose save area slot is that wide.
va_arg_class_bytes :: proc(count: int, floating: [2]bool) -> (gp_bytes: int, sse_bytes: int) {
	if count < 0 {
		return 0, 0
	}
	for k in 0 ..< count {
		if floating[k] {
			sse_bytes += 16
			continue
		}
		gp_bytes += 8
	}
	return gp_bytes, sse_bytes
}

// llvm_va_copy_eightbytes copies the eightbytes of an aggregate that is in the
// registers into the object that holds the value, each from the register of its
// class, or from the caller's area when the registers had no room.
llvm_va_copy_eightbytes :: proc(l: ^Llvm, state: LlvmVaList, slot: llvm.LLVMValueRef, count: int, floating: [2]bool, fits: llvm.LLVMValueRef) {
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	gp64 := llvm.LLVMBuildZExt(l.builder, state.gp, i64, clone_cstring("gp64"))
	fp64 := llvm.LLVMBuildZExt(l.builder, state.fp, i64, clone_cstring("fp64"))
	gp_index, sse_index := 0, 0
	for k in 0 ..< count {
		offset: llvm.LLVMValueRef
		if floating[k] {
			offset = llvm.LLVMBuildAdd(l.builder, fp64, llvm.LLVMConstInt(i64, u64(16 * sse_index), 0), clone_cstring(""))
			sse_index += 1
		} else {
			offset = llvm.LLVMBuildAdd(l.builder, gp64, llvm.LLVMConstInt(i64, u64(8 * gp_index), 0), clone_cstring(""))
			gp_index += 1
		}
		from_save := llvm.LLVMBuildGEP2(l.builder, byte, state.save, &offset, 1, clone_cstring(""))
		stack_index := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		from_overflow := llvm.LLVMBuildGEP2(l.builder, byte, state.overflow, raw_data(stack_index[:]), 1, clone_cstring(""))
		source := llvm.LLVMBuildSelect(l.builder, fits, from_save, from_overflow, clone_cstring(""))
		loaded := llvm.LLVMBuildLoad2(l.builder, i64, llvm.LLVMBuildBitCast(l.builder, source, pointer, clone_cstring("")), clone_cstring(""))
		at := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(k * 8), 0)}
		place := llvm.LLVMBuildGEP2(l.builder, byte, slot, raw_data(at[:]), 1, clone_cstring(""))
		llvm.LLVMBuildStore(l.builder, loaded, llvm.LLVMBuildBitCast(l.builder, place, pointer, clone_cstring("")))
	}
}

// llvm_va_copy_whole copies an aggregate that is always in the caller's area,
// whole, into the object that holds the value.
llvm_va_copy_whole :: proc(l: ^Llvm, state: LlvmVaList, slot: llvm.LLVMValueRef, size: int) {
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	pointer := llvm.LLVMPointerTypeInContext(l.ctx, 0)
	destination := llvm.LLVMBuildBitCast(l.builder, slot, pointer, clone_cstring(""))
	// An argument on the stack is eight byte aligned, which is what both sides are
	// promised here: a copy that claimed more would be lowered to a move that faults
	// on the odd one out.
	llvm.LLVMBuildMemCpy(l.builder, destination, 8, state.overflow, 8, llvm.LLVMConstInt(i64, u64(size), 0))
}

// llvm_va_move_on moves the va_list past the argument it just read: the offsets by
// the registers it used, or, when it came from the caller's area, that area by its
// size.
llvm_va_move_on :: proc(l: ^Llvm, state: LlvmVaList, gp_bytes, sse_bytes, rounded: int, fits: llvm.LLVMValueRef) {
	i32 := llvm.LLVMInt32TypeInContext(l.ctx)
	i64 := llvm.LLVMInt64TypeInContext(l.ctx)
	byte := llvm.LLVMInt8TypeInContext(l.ctx)
	gp_next := llvm.LLVMBuildAdd(l.builder, state.gp, llvm.LLVMConstInt(i32, u64(gp_bytes), 0), clone_cstring(""))
	fp_next := llvm.LLVMBuildAdd(l.builder, state.fp, llvm.LLVMConstInt(i32, u64(sse_bytes), 0), clone_cstring(""))
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildSelect(l.builder, fits, gp_next, state.gp, clone_cstring("")), llvm_va_field(l, state.list, 0))
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildSelect(l.builder, fits, fp_next, state.fp, clone_cstring("")), llvm_va_field(l, state.list, 4))
	advance := [1]llvm.LLVMValueRef{llvm.LLVMConstInt(i64, u64(rounded), 0)}
	past := llvm.LLVMBuildGEP2(l.builder, byte, state.overflow, raw_data(advance[:]), 1, clone_cstring(""))
	llvm.LLVMBuildStore(l.builder, llvm.LLVMBuildSelect(l.builder, fits, state.overflow, past, clone_cstring("")), llvm_va_field(l, state.list, 8))
}

// llvm_va_arg_aggregate reads an aggregate out of a va_list the way the ABI put it
// there: each eightbyte comes from the register save area while the registers of
// its class are left, and from the caller's area after that, where an eightbyte
// that is not an integer register sits sixteen bytes into its slot (3.5.7). The
// eightbytes are copied into an object of the type, which is the value.
llvm_va_arg_aggregate :: proc(l: ^Llvm, list: llvm.LLVMValueRef, type_id: TypeId) -> llvm.LLVMValueRef {
	types := &l.c.pool.types
	size := int(type_size(types, type_id))
	rounded := int(align_up(u64(max(size, 1)), 8))
	floating: [2]bool
	count := va_arg_eightbytes(types, type_id, &floating)
	gp_bytes, sse_bytes := va_arg_class_bytes(count, floating)
	state := llvm_va_list_reads(l, list)
	fits := llvm.LLVMConstInt(llvm.LLVMIntTypeInContext(l.ctx, 1), 0, 0)
	if count >= 0 {
		fits = llvm_va_registers_hold(l, state, gp_bytes, sse_bytes)
	}
	slot := llvm.LLVMBuildAlloca(l.builder, llvm_type(l, type_id), clone_cstring("va_aggregate"))
	if count < 0 {
		llvm_va_copy_whole(l, state, slot, size)
	} else {
		llvm_va_copy_eightbytes(l, state, slot, count, floating, fits)
	}
	llvm_va_move_on(l, state, gp_bytes, sse_bytes, rounded, fits)
	return llvm.LLVMBuildLoad2(l.builder, llvm_type(l, type_id), slot, clone_cstring("va_value"))
}
