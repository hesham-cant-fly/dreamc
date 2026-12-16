package llvm

// The LLVM C API, the part the LLVM backend uses. LLVM is linked into the
// compiler as a library, so the backend builds a module through these calls
// instead of writing text that another program would read.
//
// The declarations are the ones of llvm-c/Core.h, llvm-c/Target.h and
// llvm-c/TargetMachine.h of LLVM 17, under the names the C API gives them. They
// sit in one plain foreign block: which library they come from is the build's
// business (see build.odin), not the source's.

import "core:c"

// A reference to one of LLVM's objects. Each one is opaque: the calls below are
// the only way to work with it.
LLVMContextRef :: distinct rawptr
LLVMModuleRef :: distinct rawptr
LLVMTypeRef :: distinct rawptr
LLVMValueRef :: distinct rawptr
LLVMBasicBlockRef :: distinct rawptr
LLVMBuilderRef :: distinct rawptr
LLVMTargetRef :: distinct rawptr
LLVMTargetMachineRef :: distinct rawptr
LLVMTargetDataRef :: distinct rawptr
LLVMAttributeRef :: distinct rawptr

LLVMBool :: c.int

// LLVMTypeKind, what an LLVMTypeRef is.
LLVMTypeKind :: enum c.int {
	Void = 0,
	Half = 1,
	Float = 2,
	Double = 3,
	X86_FP80 = 4,
	FP128 = 5,
	PPC_FP128 = 6,
	Label = 7,
	Integer = 8,
	Function = 9,
	Struct = 10,
	Array = 11,
	Pointer = 12,
	Vector = 13,
	Metadata = 14,
	X86_MMX = 15,
	Token = 16,
	ScalableVector = 17,
	BFloat = 18,
	X86_AMX = 19,
}

// LLVMIntPredicate, how two integers are compared. The values start at 32: the
// C API numbers them the way LLVM's own instruction does.
LLVMIntPredicate :: enum c.int {
	EQ = 32,
	NE = 33,
	UGT = 34,
	UGE = 35,
	ULT = 36,
	ULE = 37,
	SGT = 38,
	SGE = 39,
	SLT = 40,
	SLE = 41,
}

// LLVMRealPredicate, how two floating point numbers are compared. The ordered
// ones are false when either side is a NaN, the unordered ones true.
LLVMRealPredicate :: enum c.int {
	PredicateFalse = 0,
	OEQ = 1,
	OGT = 2,
	OGE = 3,
	OLT = 4,
	OLE = 5,
	ONE = 6,
	ORD = 7,
	UNO = 8,
	UEQ = 9,
	UGT = 10,
	UGE = 11,
	ULT = 12,
	ULE = 13,
	UNE = 14,
	PredicateTrue = 15,
}

// LLVMAtomicOrdering, the memory order of an atomic operation.
LLVMAtomicOrdering :: enum c.int {
	NotAtomic = 0,
	Unordered = 1,
	Monotonic = 2,
	Acquire = 4,
	Release = 5,
	AcquireRelease = 6,
	SequentiallyConsistent = 7,
}

// LLVMAtomicRMWBinOp, the read-modify-write operations an atomic object takes.
LLVMAtomicRMWBinOp :: enum c.int {
	Xchg = 0,
	Add = 1,
	Sub = 2,
	And = 3,
	Nand = 4,
	Or = 5,
	Xor = 6,
	Max = 7,
	Min = 8,
	UMax = 9,
	UMin = 10,
	FAdd = 11,
	FSub = 12,
}

// LLVMCodeGenFileType, what the target machine writes.
LLVMCodeGenFileType :: enum c.int {
	AssemblyFile = 0,
	ObjectFile = 1,
}

// LLVMCodeGenOptLevel, how hard the target machine optimizes.
LLVMCodeGenOptLevel :: enum c.int {
	None = 0,
	Less = 1,
	Default = 2,
	Aggressive = 3,
}

// LLVMRelocMode, which code the target machine may assume.
LLVMRelocMode :: enum c.int {
	Default = 0,
	Static = 1,
	PIC = 2,
	DynamicNoPic = 3,
	ROPI = 4,
	RWPI = 5,
	ROPI_RWPI = 6,
}

// LLVMCodeModel, which address range the target machine may assume.
LLVMCodeModel :: enum c.int {
	Default = 0,
	JITDefault = 1,
	Tiny = 2,
	Small = 3,
	Kernel = 4,
	Medium = 5,
	Large = 6,
}

// LLVMLinkage, which other translation units can see an object. External is the
// default, Internal is what a static object gets.
LLVMLinkage :: enum c.int {
	External = 0,
	AvailableExternally = 1,
	LinkOnceAny = 2,
	LinkOnceODR = 3,
	LinkOnceODRAutoHide = 4,
	WeakAny = 5,
	WeakODR = 6,
	Appending = 7,
	Internal = 8,
	Private = 9,
	ExternalWeak = 12,
	Ghost = 13,
	Common = 14,
	DLLImport = 15,
	DLLExport = 16,
}

// LLVMThreadLocalMode is how a thread-local object is found at run time.
LLVMThreadLocalMode :: enum c.int {
	NotThreadLocal,
	GeneralDynamic,
	LocalDynamic,
	InitialExec,
	LocalExec,
}

// LLVMInlineAsmDialect, which assembler reads an inline assembly string.
LLVMInlineAsmDialect :: enum c.int {
	ATT = 0,
	Intel = 1,
}

foreign {
	// ---- Messages ----

	// LLVMDisposeMessage frees a string LLVM handed back.
	LLVMDisposeMessage :: proc(message: cstring) ---

	// ---- Contexts and modules ----

	LLVMContextCreate :: proc() -> LLVMContextRef ---
	LLVMContextDispose :: proc(ctx: LLVMContextRef) ---
	LLVMModuleCreateWithNameInContext :: proc(name: cstring, ctx: LLVMContextRef) -> LLVMModuleRef ---
	LLVMDisposeModule :: proc(module: LLVMModuleRef) ---
	LLVMPrintModuleToString :: proc(module: LLVMModuleRef) -> cstring ---
	LLVMSetSourceFileName :: proc(module: LLVMModuleRef, name: cstring, length: c.size_t) ---
	LLVMSetTarget :: proc(module: LLVMModuleRef, triple: cstring) ---
	LLVMSetModuleDataLayout :: proc(module: LLVMModuleRef, layout: LLVMTargetDataRef) ---
	LLVMGetDefaultTargetTriple :: proc() -> cstring ---

	// ---- Types ----

	LLVMVoidTypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMInt8TypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMInt16TypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMInt32TypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMInt64TypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMIntTypeInContext :: proc(ctx: LLVMContextRef, bits: c.uint) -> LLVMTypeRef ---
	LLVMFloatTypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMDoubleTypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMX86FP80TypeInContext :: proc(ctx: LLVMContextRef) -> LLVMTypeRef ---
	LLVMPointerTypeInContext :: proc(ctx: LLVMContextRef, address_space: c.uint) -> LLVMTypeRef ---
	LLVMArrayType2 :: proc(element: LLVMTypeRef, count: u64) -> LLVMTypeRef ---
	LLVMGetUndef :: proc(type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMStructTypeInContext :: proc(ctx: LLVMContextRef, elements: [^]LLVMTypeRef, count: c.uint, packed: LLVMBool) -> LLVMTypeRef ---
	LLVMFunctionType :: proc(result: LLVMTypeRef, params: [^]LLVMTypeRef, count: c.uint, is_variadic: LLVMBool) -> LLVMTypeRef ---
	LLVMGetTypeKind :: proc(type: LLVMTypeRef) -> LLVMTypeKind ---
	LLVMGetIntTypeWidth :: proc(type: LLVMTypeRef) -> c.uint ---
	LLVMGetElementType :: proc(type: LLVMTypeRef) -> LLVMTypeRef ---
	LLVMGetArrayLength2 :: proc(type: LLVMTypeRef) -> u64 ---
	LLVMCountStructElementTypes :: proc(type: LLVMTypeRef) -> c.uint ---
	LLVMStructGetTypeAtIndex :: proc(type: LLVMTypeRef, index: c.uint) -> LLVMTypeRef ---
	LLVMGetReturnType :: proc(type: LLVMTypeRef) -> LLVMTypeRef ---
	LLVMCountParamTypes :: proc(type: LLVMTypeRef) -> c.uint ---
	LLVMGetParamTypes :: proc(type: LLVMTypeRef, out: [^]LLVMTypeRef) ---
	LLVMIsFunctionVarArg :: proc(type: LLVMTypeRef) -> LLVMBool ---
	LLVMTypeOf :: proc(value: LLVMValueRef) -> LLVMTypeRef ---
	LLVMGetTypeContext :: proc(type: LLVMTypeRef) -> LLVMContextRef ---

	// ---- Constants ----

	LLVMConstInt :: proc(type: LLVMTypeRef, value: c.ulonglong, sign_extend: LLVMBool) -> LLVMValueRef ---
	LLVMConstReal :: proc(type: LLVMTypeRef, value: c.double) -> LLVMValueRef ---
	LLVMConstNull :: proc(type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstPointerNull :: proc(type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstStringInContext :: proc(ctx: LLVMContextRef, text: cstring, length: c.uint, dont_null_terminate: LLVMBool) -> LLVMValueRef ---
	LLVMConstArray2 :: proc(element: LLVMTypeRef, values: [^]LLVMValueRef, count: u64) -> LLVMValueRef ---
	LLVMConstStructInContext :: proc(ctx: LLVMContextRef, values: [^]LLVMValueRef, count: c.uint, packed: LLVMBool) -> LLVMValueRef ---
	LLVMConstGEP2 :: proc(type: LLVMTypeRef, value: LLVMValueRef, indices: [^]LLVMValueRef, count: c.uint) -> LLVMValueRef ---
	LLVMConstBitCast :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstTrunc :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstSExt :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstZExt :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstSIToFP :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstUIToFP :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstFPToSI :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstFPToUI :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstFPTrunc :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstFPExt :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstPtrToInt :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstIntToPtr :: proc(value: LLVMValueRef, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMConstAdd :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstSub :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstMul :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstAnd :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstOr :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstXor :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstShl :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstAShr :: proc(left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstICmp :: proc(predicate: LLVMIntPredicate, left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstFCmp :: proc(predicate: LLVMRealPredicate, left, right: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstNeg :: proc(value: LLVMValueRef) -> LLVMValueRef ---
	LLVMConstNot :: proc(value: LLVMValueRef) -> LLVMValueRef ---
	LLVMIsConstant :: proc(value: LLVMValueRef) -> LLVMBool ---

	// ---- Globals ----

	LLVMAddGlobal :: proc(module: LLVMModuleRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMGetNamedGlobal :: proc(module: LLVMModuleRef, name: cstring) -> LLVMValueRef ---
	LLVMSetInitializer :: proc(global, constant: LLVMValueRef) ---
	LLVMSetGlobalConstant :: proc(global: LLVMValueRef, is_constant: LLVMBool) ---
	LLVMSetLinkage :: proc(global: LLVMValueRef, linkage: LLVMLinkage) ---
	LLVMSetAlignment :: proc(value: LLVMValueRef, bytes: c.uint) ---
	LLVMSetThreadLocal :: proc(global: LLVMValueRef, is_thread_local: LLVMBool) ---
	LLVMSetThreadLocalMode :: proc(global: LLVMValueRef, mode: LLVMThreadLocalMode) ---

	// ---- Functions ----

	LLVMAddFunction :: proc(module: LLVMModuleRef, name: cstring, type: LLVMTypeRef) -> LLVMValueRef ---
	LLVMGetNamedFunction :: proc(module: LLVMModuleRef, name: cstring) -> LLVMValueRef ---
	LLVMGlobalGetValueType :: proc(global: LLVMValueRef) -> LLVMTypeRef ---
	LLVMGetParam :: proc(function: LLVMValueRef, index: c.uint) -> LLVMValueRef ---
	LLVMCountParams :: proc(function: LLVMValueRef) -> c.uint ---
	LLVMIsDeclaration :: proc(global: LLVMValueRef) -> LLVMBool ---
	LLVMSetValueName2 :: proc(value: LLVMValueRef, name: cstring, length: c.size_t) ---

	// ---- Basic blocks and the builder ----

	LLVMAppendBasicBlockInContext :: proc(ctx: LLVMContextRef, function: LLVMValueRef, name: cstring) -> LLVMBasicBlockRef ---
	LLVMPositionBuilderAtEnd :: proc(builder: LLVMBuilderRef, block: LLVMBasicBlockRef) ---
	LLVMPositionBuilderBefore :: proc(builder: LLVMBuilderRef, instruction: LLVMValueRef) ---
	LLVMGetInsertBlock :: proc(builder: LLVMBuilderRef) -> LLVMBasicBlockRef ---
	LLVMGetBasicBlockTerminator :: proc(block: LLVMBasicBlockRef) -> LLVMValueRef ---
	LLVMCreateBuilderInContext :: proc(ctx: LLVMContextRef) -> LLVMBuilderRef ---
	LLVMDisposeBuilder :: proc(builder: LLVMBuilderRef) ---

	// ---- Instructions ----

	LLVMBuildRetVoid :: proc(builder: LLVMBuilderRef) -> LLVMValueRef ---
	LLVMBuildRet :: proc(builder: LLVMBuilderRef, value: LLVMValueRef) -> LLVMValueRef ---
	LLVMBuildBr :: proc(builder: LLVMBuilderRef, target: LLVMBasicBlockRef) -> LLVMValueRef ---
	LLVMBuildCondBr :: proc(builder: LLVMBuilderRef, condition: LLVMValueRef, then_block, else_block: LLVMBasicBlockRef) -> LLVMValueRef ---
	LLVMBuildSwitch :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, else_block: LLVMBasicBlockRef, cases: c.uint) -> LLVMValueRef ---
	LLVMAddCase :: proc(switch_inst: LLVMValueRef, on_value: LLVMValueRef, destination: LLVMBasicBlockRef) ---
	LLVMBuildUnreachable :: proc(builder: LLVMBuilderRef) -> LLVMValueRef ---
	LLVMBuildAdd :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSub :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildMul :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildUDiv :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSDiv :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildURem :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSRem :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFAdd :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFSub :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFMul :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFDiv :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildAnd :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildOr :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildXor :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildShl :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildLShr :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildAShr :: proc(builder: LLVMBuilderRef, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildNeg :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFNeg :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildNot :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildICmp :: proc(builder: LLVMBuilderRef, predicate: LLVMIntPredicate, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFCmp :: proc(builder: LLVMBuilderRef, predicate: LLVMRealPredicate, left, right: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildAlloca :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildArrayAlloca :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, count: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildLoad2 :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, pointer: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildStore :: proc(builder: LLVMBuilderRef, value, pointer: LLVMValueRef) -> LLVMValueRef ---
	LLVMBuildGEP2 :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, pointer: LLVMValueRef, indices: [^]LLVMValueRef, count: c.uint, name: cstring) -> LLVMValueRef ---
	LLVMBuildInBoundsGEP2 :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, pointer: LLVMValueRef, indices: [^]LLVMValueRef, count: c.uint, name: cstring) -> LLVMValueRef ---
	LLVMBuildBitCast :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildPointerCast :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildIntToPtr :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildPtrToInt :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildTrunc :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSExt :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildZExt :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFPToSI :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFPToUI :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSIToFP :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildUIToFP :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFPTrunc :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildFPExt :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildZExtOrBitCast :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSExtOrBitCast :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildTruncOrBitCast :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildSelect :: proc(builder: LLVMBuilderRef, condition, then_value, else_value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildVAArg :: proc(builder: LLVMBuilderRef, list: LLVMValueRef, type: LLVMTypeRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildCall2 :: proc(builder: LLVMBuilderRef, type: LLVMTypeRef, function: LLVMValueRef, args: [^]LLVMValueRef, count: c.uint, name: cstring) -> LLVMValueRef ---

	// ---- Attributes ----
	//
	// The attribute of an argument that is copied into the area of the call, which
	// is how an aggregate the ABI puts in memory goes over.

	LLVMGetEnumAttributeKindForName :: proc(name: cstring, name_len: c.size_t) -> c.uint ---
	LLVMCreateEnumAttribute :: proc(ctx: LLVMContextRef, kind_id: c.uint, value: u64) -> LLVMAttributeRef ---
	LLVMCreateTypeAttribute :: proc(ctx: LLVMContextRef, kind_id: c.uint, type_ref: LLVMTypeRef) -> LLVMAttributeRef ---
	LLVMAddCallSiteAttribute :: proc(call: LLVMValueRef, index: c.uint, attribute: LLVMAttributeRef) ---
	LLVMAddAttributeAtIndex :: proc(function: LLVMValueRef, index: c.uint, attribute: LLVMAttributeRef) ---
	LLVMBuildIsNull :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildIsNotNull :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, name: cstring) -> LLVMValueRef ---
	LLVMBuildExtractValue :: proc(builder: LLVMBuilderRef, value: LLVMValueRef, index: c.uint, name: cstring) -> LLVMValueRef ---
	LLVMBuildInsertValue :: proc(builder: LLVMBuilderRef, value, element: LLVMValueRef, index: c.uint, name: cstring) -> LLVMValueRef ---
	LLVMBuildMemCpy :: proc(builder: LLVMBuilderRef, destination: LLVMValueRef, destination_align: u32, source: LLVMValueRef, source_align: u32, size: LLVMValueRef) -> LLVMValueRef ---
	LLVMBuildAtomicRMW :: proc(builder: LLVMBuilderRef, op: LLVMAtomicRMWBinOp, pointer, value: LLVMValueRef, ordering: LLVMAtomicOrdering, single_thread: LLVMBool) -> LLVMValueRef ---
	LLVMBuildAtomicCmpXchg :: proc(builder: LLVMBuilderRef, pointer, compare, value: LLVMValueRef, success: LLVMAtomicOrdering, failure: LLVMAtomicOrdering, single_thread: LLVMBool) -> LLVMValueRef ---
	LLVMBuildFence :: proc(builder: LLVMBuilderRef, ordering: LLVMAtomicOrdering, single_thread: LLVMBool, name: cstring) -> LLVMValueRef ---
	LLVMSetVolatile :: proc(value: LLVMValueRef, is_volatile: LLVMBool) ---
	LLVMSetOrdering :: proc(value: LLVMValueRef, ordering: LLVMAtomicOrdering) ---
	LLVMGetInlineAsm :: proc(type: LLVMTypeRef, asm_string: cstring, asm_string_size: c.size_t, constraints: cstring, constraints_size: c.size_t, has_side_effects: LLVMBool, is_align_stack: LLVMBool, dialect: LLVMInlineAsmDialect) -> LLVMValueRef ---

	// ---- Targets ----

	LLVMInitializeX86TargetInfo :: proc() ---
	LLVMInitializeX86Target :: proc() ---
	LLVMInitializeX86TargetMC :: proc() ---
	LLVMInitializeX86AsmParser :: proc() ---
	LLVMInitializeX86AsmPrinter :: proc() ---
	LLVMGetTargetFromTriple :: proc(triple: cstring, target: ^LLVMTargetRef, error: ^cstring) -> LLVMBool ---
	LLVMCreateTargetMachine :: proc(target: LLVMTargetRef, triple: cstring, cpu: cstring, features: cstring, level: LLVMCodeGenOptLevel, reloc: LLVMRelocMode, code_model: LLVMCodeModel) -> LLVMTargetMachineRef ---
	LLVMDisposeTargetMachine :: proc(machine: LLVMTargetMachineRef) ---
	LLVMTargetMachineEmitToFile :: proc(machine: LLVMTargetMachineRef, module: LLVMModuleRef, path: cstring, file_type: LLVMCodeGenFileType, error: ^cstring) -> LLVMBool ---
	LLVMCreateTargetDataLayout :: proc(machine: LLVMTargetMachineRef) -> LLVMTargetDataRef ---
	LLVMDisposeTargetData :: proc(data: LLVMTargetDataRef) ---
	LLVMStoreSizeOfType :: proc(data: LLVMTargetDataRef, type: LLVMTypeRef) -> c.ulonglong ---
	LLVMABIAlignmentOfType :: proc(data: LLVMTargetDataRef, type: LLVMTypeRef) -> c.ulonglong ---
	LLVMVerifyModule :: proc(module: LLVMModuleRef, action: c.int, out_message: ^cstring) -> LLVMBool ---
}
