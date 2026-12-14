package main

// The LLVM backend for x86-64 Linux: the compiler builds an LLVM module of the
// checked tree, LLVM's own x86 target turns it into an object file, and the
// driver links that object with cc, the same way it links the assembly the
// other backend writes.
//
// The library is linked into the compiler (see build.odin), so this is the real
// LLVM: the module goes through its verifier, its target machine and its
// object writer. Without an LLVM installation to link against, the compiler is
// built without this backend and --target llvm says so.

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import "llvm"

// DREAMC_LLVM is true when the compiler was built against LLVM. build.odin sets
// it from whether it found llvm-config.
DREAMC_LLVM :: #config(DREAMC_LLVM, false)

// LLVM_TRIPLE is the target the module is built for.
LLVM_TRIPLE :: "x86_64-unknown-linux-gnu"

// llvm_target_emit_object writes the object file of the program at path. It
// returns false when the module could not be built or written, with the reason
// already reported as a diagnostic.
llvm_target_emit_object :: proc(c: ^Codegen, path: string) -> bool {
	return llvm_build_module(c, path, .ObjectFile)
}

// llvm_target_emit_assembly writes the assembly LLVM's own x86 backend makes of
// the program, which is what -S shows.
llvm_target_emit_assembly :: proc(c: ^Codegen, out: ^strings.Builder) -> bool {
	path := "/tmp/dreamc-llvm-assembly.s"
	defer os.remove(path)
	if !llvm_build_module(c, path, .AssemblyFile) {
		return false
	}
	text, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("Error: can't read '%s': %v", path, err)
		return false
	}
	strings.write_string(out, string(text))
	return true
}

// llvm_build_module builds the module of the file and asks LLVM to write it out
// as an object file or as assembly.
llvm_build_module :: proc(c: ^Codegen, path: string, file_type: llvm.LLVMCodeGenFileType) -> bool {
	l := Llvm{
		c       = c,
		ctx     = llvm.LLVMContextCreate(),
		builder = nil,
		types   = make(map[TypeId]llvm.LLVMTypeRef),
		values  = make(map[SymbolId]llvm.LLVMValueRef),
		globals = make(map[string]llvm.LLVMValueRef),
		strings = make(map[string]llvm.LLVMValueRef),
		floats  = make(map[u64]llvm.LLVMValueRef),
		labels  = make(map[string]llvm.LLVMBasicBlockRef),
		case_blocks = make(map[NodeId]llvm.LLVMBasicBlockRef),
		case_next = make(map[NodeId]llvm.LLVMBasicBlockRef),
		vla_sizes = make(map[SymbolId]llvm.LLVMValueRef),
	}
	defer llvm_destroy(&l)
	if !llvm_setup(&l, path) {
		return false
	}
	llvm_file(&l)
	if os.get_env("DREAMC_LLVM_IR", context.temp_allocator) != "" {
		fmt.eprintln(string(llvm.LLVMPrintModuleToString(l.module)))
	}
	return llvm_write_module(&l, path, file_type)
}

// llvm_setup makes the module and the target machine that writes it out.
llvm_setup :: proc(l: ^Llvm, path: string) -> bool {
	llvm.LLVMInitializeX86TargetInfo()
	llvm.LLVMInitializeX86Target()
	llvm.LLVMInitializeX86TargetMC()
	llvm.LLVMInitializeX86AsmParser()
	llvm.LLVMInitializeX86AsmPrinter()
	l.builder = llvm.LLVMCreateBuilderInContext(l.ctx)
	l.module = llvm.LLVMModuleCreateWithNameInContext("dreamc", l.ctx)
	llvm.LLVMSetTarget(l.module, LLVM_TRIPLE)

	target: llvm.LLVMTargetRef
	message: cstring
	if llvm.LLVMGetTargetFromTriple(LLVM_TRIPLE, &target, &message) != 0 {
		fmt.eprintfln("Error: LLVM does not know the target %s: %s", LLVM_TRIPLE, message)
		llvm.LLVMDisposeMessage(message)
		return false
	}
	l.machine = llvm.LLVMCreateTargetMachine(
		target,
		LLVM_TRIPLE,
		"generic",
		"",
		.Default,
		.Static,
		.Default,
	)
	if l.machine == nil {
		fmt.eprintln("Error: LLVM could not make a target machine")
		return false
	}
	l.data = llvm.LLVMCreateTargetDataLayout(l.machine)
	llvm.LLVMSetModuleDataLayout(l.module, l.data)
	return true
}

// llvm_destroy frees everything the backend made. The context frees the module,
// the types and the values that were built in it.
llvm_destroy :: proc(l: ^Llvm) {
	if l.data != nil {
		llvm.LLVMDisposeTargetData(l.data)
	}
	if l.machine != nil {
		llvm.LLVMDisposeTargetMachine(l.machine)
	}
	if l.builder != nil {
		llvm.LLVMDisposeBuilder(l.builder)
	}
	if l.module != nil {
		llvm.LLVMDisposeModule(l.module)
	}
	if l.ctx != nil {
		llvm.LLVMContextDispose(l.ctx)
	}
	delete(l.types)
	delete(l.values)
	delete(l.globals)
	delete(l.strings)
	delete(l.floats)
	delete(l.labels)
	delete(l.case_blocks)
	delete(l.case_next)
	delete(l.vla_sizes)
	delete(l.breaks)
	delete(l.continues)
}

// llvm_file writes every declaration of the file into the module: the global
// variables, then the functions, then the entry point.
llvm_file :: proc(l: ^Llvm) {
	llvm_declare_functions(l)
	unit := l.c.ast.nodes[l.c.ast.root].data.(TranslationUnit)
	for decl in ast_list(l.c.ast, unit.decls) {
		#partial switch data in l.c.ast.nodes[decl].data {
		case FunctionDef:
			llvm_function(l, decl, data)
		case Declaration:
			llvm_global_declaration(l, data)
		}
	}
	llvm_emit_start(l)
}

// llvm_write_module asks LLVM to check the module and write it out. A module that
// does not verify is a bug in this backend, so it is reported instead of being
// written.
llvm_write_module :: proc(l: ^Llvm, path: string, file_type: llvm.LLVMCodeGenFileType) -> bool {
	message: cstring
	if llvm.LLVMVerifyModule(l.module, 1, &message) != 0 {
		fmt.eprintfln("Error: the module does not verify: %s", message)
		llvm.LLVMDisposeMessage(message)
		return false
	}
	if text := llvm.LLVMPrintModuleToString(l.module); text != nil {
		_ = os.write_entire_file("/tmp/dreamc.ll", transmute([]u8)string(text))
		llvm.LLVMDisposeMessage(text)
	}
	error: cstring
	if llvm.LLVMTargetMachineEmitToFile(l.machine, l.module, strings.clone_to_cstring(path, context.temp_allocator), file_type, &error) != 0 {
		fmt.eprintfln("Error: LLVM could not write '%s': %s", path, error)
		llvm.LLVMDisposeMessage(error)
		return false
	}
	return true
}

// llvm_emit_start writes the entry point the kernel jumps to: it calls main with
// the arguments the kernel passed on the stack and exits with what main
// returned, with the exit system call. The program is freestanding, like the one
// the other backend writes, so nothing else provides _start.
llvm_emit_start :: proc(l: ^Llvm) {
	text := "movq (%rsp), %rdi\n\tleaq 8(%rsp), %rsi\n\tcall main\n\tmovq %rax, %rdi\n\tmovq $$60, %rax\n\tsyscall"
	constraints := "~{memory},~{rax},~{rcx},~{rdx},~{rsi},~{rdi},~{r8},~{r9},~{r10},~{r11},~{dirflag},~{fpsr},~{flags}"
	start_type := llvm.LLVMFunctionType(llvm.LLVMVoidTypeInContext(l.ctx), nil, 0, 0)
	body := llvm.LLVMGetInlineAsm(start_type, clone_cstring(text), len(text), clone_cstring(constraints), len(constraints), 1, 0, .ATT)
	start := llvm.LLVMAddFunction(l.module, "_start", start_type)
	block := llvm.LLVMAppendBasicBlockInContext(l.ctx, start, "entry")
	llvm.LLVMPositionBuilderAtEnd(l.builder, block)
	llvm.LLVMBuildCall2(l.builder, start_type, body, nil, 0, "")
	llvm.LLVMBuildUnreachable(l.builder)
}

// llvm_global_declaration writes the objects of one declaration at file scope.
llvm_global_declaration :: proc(l: ^Llvm, declaration: Declaration) {
	for item in ast_list(l.c.ast, declaration.items) {
		init_declarator := l.c.ast.nodes[item].data.(InitDeclarator)
		symbol := llvm_symbol_of(l, init_declarator.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		llvm_global(l, symbol, declaration.specs.storage, init_declarator.init)
	}
}

// llvm_symbol_of is the symbol a declarator declares.
llvm_symbol_of :: proc(l: ^Llvm, declarator: NodeId) -> SymbolId {
	name, ok := declarator_name(l.c.ast, l.c.pool, declarator)
	if !ok {
		return NO_SYMBOL
	}
	for &symbol, id in l.c.sema.symbols {
		if symbol.name == name && symbol.decl == declarator {
			return SymbolId(id)
		}
	}
	// A declaration that repeats another one has a declarator of its own, while
	// the symbol is the one the first declaration made.
	for &symbol, id in l.c.sema.symbols {
		if symbol.name == name && (symbol.kind == .Variable || symbol.kind == .Function) {
			return SymbolId(id)
		}
	}
	return NO_SYMBOL
}

// llvm_name is the name of a symbol as the object file knows it.
llvm_name :: proc(l: ^Llvm, symbol: SymbolId) -> string {
	return pool_string(l.c.pool, l.c.sema.symbols[symbol].name)
}
