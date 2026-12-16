package main

import "core:fmt"
import "core:strings"

// The x86-64 backend for Linux, System V ABI, freestanding: the program it
// writes makes its own syscalls, it does not need a C library.
//
// The code is a stack machine on %rax. A binary operator evaluates its left
// side into %rax, pushes it, evaluates the right side, and combines the two
// with the right side in %rcx. Every value lives in a 64 bit register and is
// widened to 64 bits when it is loaded; a store writes back only as many bytes
// as the type has.
//
// A function keeps its locals in its frame, below %rbp, one 8 byte slot per
// object rounded up to 8. Parameters are copied into their slots on entry.
// Calls use the six integer registers %rdi %rsi %rdx %rcx %r8 %r9, and further
// arguments go on the stack.
//
// Not done yet, and reported as errors instead of being compiled wrong:
// floating point, structs passed or returned by value, variable length arrays
// and bit-fields.

// The size of a slot in the frame.
X86_SLOT :: 8

// How much room the frame keeps for the long double slots that were not foreseen
// while it was laid out. The spare area is handed out again for each statement, so
// this is room for one statement's worth of them.
X86_SPARE_BYTES :: 1024

// The registers of the first six integer arguments, in order.
X86_ARG_REGS := [6]string{"%rdi", "%rsi", "%rdx", "%rcx", "%r8", "%r9"}

// The registers of the first eight floating point arguments.
X86_FLOAT_ARG_REGS := [8]string{"%xmm0", "%xmm1", "%xmm2", "%xmm3", "%xmm4", "%xmm5", "%xmm6", "%xmm7"}

// The registers an aggregate comes back in, one for each eightbyte of its class
// (3.2.3).
X86_RESULT_REGS := [2]string{"%rax", "%rdx"}

X86 :: struct {
	c: ^Codegen,
	b: ^strings.Builder,
	// Where each local and parameter lives, as a positive offset below %rbp.
	frame:      map[SymbolId]u64,
	frame_size: u64,
	// The label the body of the function jumps to for its return, and the type the
	// value of a return statement is converted to.
	return_label: string,
	result_type:  TypeId,
	// What break and continue jump to, innermost last.
	breaks:    [dynamic]string,
	continues: [dynamic]string,
	// The labels of the C gotos, made on first use.
	jumps:     map[string]string,
	// The assembly label of every case and default of the switch being emitted.
	case_labels: map[NodeId]string,
	// Where the result of each call that returns an aggregate lands, as a
	// positive offset below %rbp.
	temp_slots: map[NodeId]u64,
	// Where the stack pointer of a call is kept while its arguments are placed:
	// the area for the arguments that do not fit in registers is aligned from it,
	// and put back from it after the call.
	stack_slots: map[NodeId]u64,
	// Where the hidden pointer of a call that returns a big aggregate is kept:
	// %rdi holds it at entry, and the body is free to use %rdi afterwards.
	return_pointer_slot: u64,
	// The slot that holds the byte size of each variable length array, which is
	// what sizeof of one needs at run time. A VLA's own slot holds its address.
	vla_sizes: map[SymbolId]u64,
	// The objects of the frame that ask for a stricter alignment than the stack
	// gives: the slot holds their address, which the prologue works out.
	over_aligned: map[SymbolId]X86OverAligned,
	// The thread-local objects in the order they are written, and how far each one
	// is from the end of the block the thread pointer points at, by label.
	tls_items: [dynamic]TlsItem,
	// The objects with static storage duration that are declared inside a block,
	// written out with the other objects of the file.
	static_locals: [dynamic]SymbolId,
	// The initial value of each of them, as the declaration gave it.
	static_local_inits: map[SymbolId]NodeId,
	tls:       map[string]bool,
	// Where the register save area of a variadic function is, as a positive offset
	// below %rbp, and how many of its named parameters arrived in an integer and
	// in a floating point register, which is where the arguments after them begin.
	vararg_save:    u64,
	named_integers: int,
	named_floats:   int,
	// The first byte of the spare area the long double slots fall back on, and how
	// much of it has been used.
	spare_start: u64,
	spare_used:  u64,
	// The objects whose initial value is written somewhere, and the ones already
	// written: a declaration may be repeated, and the object is written once
	// (6.9.2).
	initialized: map[SymbolId]bool,
	emitted:     map[SymbolId]bool,
	// The jump tables of the switches that are dense enough to be one, written out
	// with the strings at the end of the object.
	jump_tables: [dynamic]X86JumpTable,
}

// TlsItem is a thread-local object. The program has one thread, so all of them
// live in one block, and an access is the thread pointer plus a distance.
TlsItem :: struct {
	label:   string,
	type_id: TypeId,
	init:    NodeId,
	size:    u64,
	// Set when the object is static, so it is a symbol of this file alone (6.2.2p3).
	internal: bool,
}

x86_64_emit :: proc(c: ^Codegen) {
	f := X86{c = c, b = c.out}
	defer delete(f.frame)
	defer delete(f.temp_slots)
	defer delete(f.stack_slots)
	defer delete(f.vla_sizes)
	defer delete(f.over_aligned)
	defer delete(f.tls_items)
	defer delete(f.tls)
	defer delete(f.initialized)
	defer delete(f.emitted)
	defer delete(f.jumps)
	defer delete(f.static_locals)
	defer delete(f.static_local_inits)
	defer delete(f.breaks)
	defer delete(f.continues)
	defer delete(f.case_labels)
	defer {
		for table in f.jump_tables {
			delete(table.targets)
		}
		delete(f.jump_tables)
	}
	strings.write_string(f.b, "\t.text\n")
	x86_collect_initialized(&f)
	x86_collect_tls(&f)
	x86_emit_file(&f)
	// The entry point and the thread pointer are the program's, not the file's: a
	// program is many objects, and the one that defines main carries them.
	if c.defines_main && !c.hosted {
		x86_emit_start(&f)
		x86_emit_tls(&f)
	} else {
		x86_emit_thread_locals(&f)
	}
	x86_emit_strings(&f)
	x86_emit_jump_tables(&f)
	// The object says the stack it runs on needs no permission to be executed, which
	// is what every object is expected to say: without it the linker marks the whole
	// program's stack executable, since it cannot tell whether this object needs one.
	x86_emit(&f, ".section .note.GNU-stack,\"\",@progbits")
}

x86_emit :: proc(f: ^X86, format: string, args: ..any) {
	strings.write_byte(f.b, '\t')
	fmt.sbprintf(f.b, format, ..args)
	strings.write_byte(f.b, '\n')
}

// x86_label_line writes a label at the start of a line.
x86_label_line :: proc(f: ^X86, label: string) {
	fmt.sbprintf(f.b, "%s:\n", label)
}

// ---------------------------------------------------------------------------
// The file
// ---------------------------------------------------------------------------

// x86_emit_start writes the entry point: it calls main and exits with what main
// returned, with the exit system call.
@(private = "file")
x86_emit_start :: proc(f: ^X86) {
	strings.write_string(f.b, "\t.globl _start\n")
	x86_label_line(f, "_start")
	x86_emit_thread_pointer(f)
	x86_emit(f, "xorl %%edi, %%edi")
	x86_emit(f, "xorl %%esi, %%esi")
	x86_emit(f, "call main")
	x86_emit(f, "movq %%rax, %%rdi")
	x86_emit(f, "movq $60, %%rax")
	x86_emit(f, "syscall")
}

// x86_emit_thread_pointer builds the block of thread-local objects and points %fs
// at its end, which is what makes them thread-local and what the linker's
// distances are measured from. The block the linker describes is a template: the
// .tbss part of it takes no space in the file, and its symbols share their
// addresses with .bss, so the objects have to be copied into a block of their own.
// The template is the PT_TLS program header, which the kernel describes in the
// auxiliary vector on the stack at the entry point. arch_prctl is system call 158
// and ARCH_SET_FS is 0x1002; when the kernel refuses, the program can not be
// thread-local at all, so it stops instead of running into a fault.
@(private = "file")
x86_emit_thread_pointer :: proc(f: ^X86) {
	// The auxiliary vector follows argv and its null: at %rsp + 16 + 8 * argc.
	x86_emit(f, "movq (%%rsp), %%rdi")
	// envp follows argv, and the auxiliary vector follows the null that ends envp.
	// How many variables the environment holds is not known here, so the null is
	// looked for: reading the vector from where argv ends would read the environment
	// as pairs of its own.
	x86_emit(f, "leaq 16(%%rsp,%%rdi,8), %%r8")
	x86_label_line(f, "8")
	x86_emit(f, "movq (%%r8), %%rax")
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz 9f")
	x86_emit(f, "addq $8, %%r8")
	x86_emit(f, "jmp 8b")
	x86_label_line(f, "9")
	x86_emit(f, "addq $8, %%r8")
	x86_emit(f, "xorl %%r9d, %%r9d")
	x86_emit(f, "xorl %%r10d, %%r10d")
	x86_emit(f, "movq $56, %%r11")
	x86_label_line(f, "1")
	x86_emit(f, "movq (%%r8), %%rax")
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz 2f")
	x86_emit(f, "cmpq $3, %%rax")
	x86_emit(f, "jne 11f")
	x86_emit(f, "movq 8(%%r8), %%r9") // AT_PHDR
	x86_label_line(f, "11")
	x86_emit(f, "cmpq $5, %%rax")
	x86_emit(f, "jne 12f")
	x86_emit(f, "movq 8(%%r8), %%r10") // AT_PHNUM
	x86_label_line(f, "12")
	x86_emit(f, "cmpq $4, %%rax")
	x86_emit(f, "jne 13f")
	x86_emit(f, "movq 8(%%r8), %%r11") // AT_PHENT
	x86_label_line(f, "13")
	x86_emit(f, "addq $16, %%r8")
	x86_emit(f, "jmp 1b")
	x86_label_line(f, "2")
	// The header whose type is PT_TLS, which is 7.
	x86_emit(f, "xorl %%r8d, %%r8d")
	x86_label_line(f, "3")
	x86_emit(f, "cmpq %%r10, %%r8")
	x86_emit(f, "jge 4f")
	x86_emit(f, "movq %%r8, %%rax")
	x86_emit(f, "imulq %%r11, %%rax")
	x86_emit(f, "addq %%r9, %%rax")
	x86_emit(f, "cmpl $7, (%%rax)")
	x86_emit(f, "je 5f")
	x86_emit(f, "incq %%r8")
	x86_emit(f, "jmp 3b")
	x86_label_line(f, "5")
	x86_emit(f, "movq 16(%%rax), %%rsi") // where the image of the block is
	x86_emit(f, "movq 32(%%rax), %%rcx") // how many bytes of it there are
	x86_emit(f, "movq 40(%%rax), %%r8") // how long the block is
	x86_emit(f, "movq 48(%%rax), %%r10") // how strictly it is aligned
	x86_emit(f, "testq %%r10, %%r10")
	x86_emit(f, "jnz 51f")
	x86_emit(f, "movq $16, %%r10")
	x86_label_line(f, "51")
	// The block is the length the linker gives the segment rounded up to that
	// alignment, which is where the distances are measured from. The number of
	// bytes of the image goes to %r9 and the alignment to %r12, because a system
	// call answers in %rcx and %r11 and would lose what is there.
	x86_emit(f, "leaq -1(%%r8,%%r10), %%r8")
	x86_emit(f, "movq %%r10, %%r11")
	x86_emit(f, "negq %%r11")
	x86_emit(f, "andq %%r11, %%r8")
	x86_emit(f, "movq %%rcx, %%r9")
	x86_emit(f, "jmp 6f")
	x86_label_line(f, "4")
	x86_emit(f, "xorl %%esi, %%esi")
	x86_emit(f, "xorl %%r9d, %%r9d")
	x86_emit(f, "xorl %%r8d, %%r8d")
	x86_emit(f, "movq $16, %%r10")
	x86_label_line(f, "6")
	// The room the block is built in is taken from the program break, as much as the
	// segment says, so no size is assumed here and a program with more thread-local
	// objects than this file has room for still starts. brk is system call 12, and it
	// answers with the break it now has, which is not the one that was asked for when
	// the request could not be met.
	x86_emit(f, "xorl %%edi, %%edi")
	x86_emit(f, "movq $12, %%rax")
	x86_emit(f, "syscall")
	x86_emit(f, "movq %%r10, %%r11")
	x86_emit(f, "negq %%r11")
	x86_emit(f, "leaq -1(%%rax,%%r10), %%rdx")
	x86_emit(f, "andq %%r11, %%rdx")
	x86_emit(f, "leaq (%%rdx,%%r8), %%rdi")
	x86_emit(f, "movq $12, %%rax")
	x86_emit(f, "syscall")
	x86_emit(f, "cmpq %%rdi, %%rax")
	x86_emit(f, "je 61f")
	x86_emit(f, "movq $99, %%rdi")
	x86_emit(f, "movq $60, %%rax")
	x86_emit(f, "syscall")
	x86_label_line(f, "61")
	// The image of .tdata goes at the start of the block, and the rest is zero.
	x86_emit(f, "movq %%r9, %%rcx")
	x86_emit(f, "movq %%rdx, %%rdi")
	x86_emit(f, "rep movsb")
	x86_emit(f, "movq %%rdx, %%rdi")
	x86_emit(f, "addq %%r9, %%rdi")
	x86_emit(f, "movq %%r8, %%rcx")
	x86_emit(f, "subq %%r9, %%rcx")
	x86_emit(f, "xorl %%eax, %%eax")
	x86_emit(f, "rep stosb")
	// The thread pointer is the end of the block, and the distances the linker
	// worked out are measured from there.
	x86_emit(f, "movq %%rdx, %%rsi")
	x86_emit(f, "addq %%r8, %%rsi")
	x86_emit(f, "movq %%rsi, __tls_thread_pointer(%%rip)")
	x86_emit(f, "movq $0x1002, %%rdi")
	x86_emit(f, "movq $158, %%rax")
	x86_emit(f, "syscall")
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz 7f")
	x86_emit(f, "movq $99, %%rdi")
	x86_emit(f, "movq $60, %%rax")
	x86_emit(f, "syscall")
	x86_label_line(f, "7")
}

// x86_collect_initialized notes which objects have an initial value somewhere, so
// that the declaration that repeats another one is not written out as well.
@(private = "file")
x86_collect_initialized :: proc(f: ^X86) {
	unit := f.c.ast.nodes[f.c.ast.root].data.(TranslationUnit)
	for decl in ast_list(f.c.ast, unit.decls) {
		data, is_declaration := f.c.ast.nodes[decl].data.(Declaration)
		if !is_declaration {
			continue
		}
		for item in ast_list(f.c.ast, data.items) {
			init_declarator := f.c.ast.nodes[item].data.(InitDeclarator)
			if init_declarator.init == NULL_NODE {
				continue
			}
			if symbol := x86_symbol_of(f, init_declarator.declarator); symbol != NO_SYMBOL {
				f.initialized[symbol] = true
			}
		}
	}
}

// x86_collect_tls walks the file for thread-local objects before any function is
// emitted, since the access to them is written into the functions, and works out
// how far each one is from the end of the block.
@(private = "file")
x86_collect_tls :: proc(f: ^X86) {
	unit := f.c.ast.nodes[f.c.ast.root].data.(TranslationUnit)
	for decl in ast_list(f.c.ast, unit.decls) {
		data, is_declaration := f.c.ast.nodes[decl].data.(Declaration)
		// An extern declaration without an initializer only promises that another file
		// has the object, so no thread-local object of that name is written here
		// (6.9.2p2).
		if is_declaration && declaration_is_thread_local(data.specs) &&
		   (data.specs.storage != .Extern || x86_declaration_initializes(f, data)) {
			x86_collect_tls_declaration(f, data)
		}
	}
	// An access names the object and lets the linker work out how far it is from the
	// thread pointer, which is what makes the object shared with code another
	// compiler built.
	for item in f.tls_items {
		f.tls[item.label] = true
	}
}

// x86_collect_tls_declaration adds the objects of one thread-local declaration.
// The block is a row of slots, so an object of more than one slot is not taken.
@(private = "file")
x86_collect_tls_declaration :: proc(f: ^X86, declaration: Declaration) {
	for item in ast_list(f.c.ast, declaration.items) {
		init_declarator := f.c.ast.nodes[item].data.(InitDeclarator)
		name, ok := declarator_name(f.c.ast, f.c.pool, init_declarator.declarator)
		if !ok {
			continue
		}
		symbol := x86_symbol_of(f, init_declarator.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		type_id := f.c.sema.symbols[symbol].type
		append(
			&f.tls_items,
			TlsItem {
				label = pool_string(f.c.pool, name),
				type_id = type_id,
				init = init_declarator.init,
				size = type_size(&f.c.pool.types, type_id),
				internal = f.c.sema.symbols[symbol].storage == .Static,
			},
		)
	}
}

// x86_emit_thread_locals writes this file's thread-local objects into the block
// the linker builds for them: .tdata for the ones with an initial value and .tbss
// for the rest, each under its own label, so that an access can be a distance from
// the thread pointer the linker works out (%tpoff) and code another compiler built
// reaches the same objects.
@(private = "file")
x86_emit_thread_locals :: proc(f: ^X86) {
	for item in f.tls_items {
		// A thread-local object another file may name is a symbol of the program, and
		// only a static one is private to this file (6.2.2p3).
		if !item.internal {
			fmt.sbprintf(f.b, "\t.globl %s\n", item.label)
		}
		if item.init == NULL_NODE {
			strings_write_line(f.b, "\t.section .tbss,\"awT\",@nobits")
			fmt.sbprintf(f.b, "\t.align 8\n%s:\n\t.zero %d\n", item.label, align_up(item.size, X86_SLOT))
			continue
		}
		strings_write_line(f.b, "\t.section .tdata,\"awT\",@progbits")
		fmt.sbprintf(f.b, "\t.align 8\n%s:\n", item.label)
		if list, is_list := f.c.ast.nodes[item.init].data.(InitList); is_list {
			x86_global_list(f, list, item.type_id)
			continue
		}
		// A string literal fills an array of char with its characters here as it does
		// anywhere else (6.7.8p14).
		if literal, is_string := f.c.ast.nodes[item.init].data.(StringLiteral); is_string && x86_is_char_array(f, item.type_id) {
			x86_global_string(f, literal, item.type_id)
			continue
		}
		x86_global_value(f, item.init, item.type_id)
	}
}

// x86_emit_tls writes what the program holds for its thread-local objects, which
// is the file that defines main and only that file: the anchor that makes the
// block exist even when no file has a thread-local object of its own, the thread
// pointer an access reads, and the room the block is built in.
@(private = "file")
x86_emit_tls :: proc(f: ^X86) {
	strings_write_line(f.b, "\t.globl __tls_anchor")
	strings_write_line(f.b, "\t.section .tbss,\"awT\",@nobits")
	strings_write_line(f.b, "\t.align 8")
	strings_write_line(f.b, "__tls_anchor:")
	strings_write_line(f.b, "\t.zero 1")
	x86_emit_thread_locals(f)
	// The thread pointer of this program, kept where an access can read it: the
	// segment register itself can not be read, and %fs:0 is not this program's to
	// define.
	strings_write_line(f.b, "\t.globl __tls_thread_pointer")
	strings_write_line(f.b, "\t.data")
	strings_write_line(f.b, "\t.align 8")
	strings_write_line(f.b, "__tls_thread_pointer:")
	strings_write_line(f.b, "\t.quad 0")
	// The room the block is built in is asked of the kernel at the entry point, so
	// nothing is reserved here.
}

// x86_emit_static_locals writes the objects with static storage duration that
// were declared inside a block: one label each, under the name the checker gave
// them, with their initial value or zero.
x86_emit_static_locals :: proc(f: ^X86) {
	for symbol in f.static_locals {
		types := &f.c.pool.types
		type_id := f.c.sema.symbols[symbol].type
		label := x86_symbol_label(f, symbol)
		size := type_size(types, type_id)
		init := x86_static_local_init(f, symbol)
		alignment := max(max(f.c.sema.symbols[symbol].alignment, type_align(types, type_id)), u64(X86_SLOT))
		if init == NULL_NODE {
			strings_write_line(f.b, "\t.bss")
			fmt.sbprintf(f.b, "\t.align %d\n", alignment)
			fmt.sbprintf(f.b, "%s:\n\t.zero %d\n", label, size)
			continue
		}
		strings_write_line(f.b, "\t.data")
		fmt.sbprintf(f.b, "\t.align %d\n", alignment)
		fmt.sbprintf(f.b, "%s:\n", label)
		if list, is_list := f.c.ast.nodes[init].data.(InitList); is_list {
			x86_global_list(f, list, type_id)
			continue
		}
		// A string literal fills an array of char with its characters (6.7.8p14).
		if literal, is_string := f.c.ast.nodes[init].data.(StringLiteral); is_string && x86_is_char_array(f, type_id) {
			x86_global_string(f, literal, type_id)
			continue
		}
		x86_global_value(f, init, type_id)
	}
	// What comes next is code again: this is written between the functions and the
	// startup code.
	strings_write_line(f.b, "\t.text")
}

// x86_switch_jump_table writes the jump through a table of case labels when the
// cases are dense enough for one, and says whether it did. The value is scaled
// back by the smallest case and looked up, so a switch over the opcodes of a
// machine, where most values from the first to the last have a case, costs one
// bounds check and one jump instead of a comparison for each case. A value with
// no case, and a value outside the table, go where the switch's default goes.
// gcc chooses a table on the same grounds: a table earns its room when the range
// it covers is no more than about twice the number of cases in it.
@(private = "file")
x86_switch_jump_table :: proc(f: ^X86, cases: ^SwitchCases, end: string) -> bool {
	if len(cases.entries) < 4 {
		return false
	}
	lo := cases.entries[0].value
	hi := cases.entries[0].value
	for entry in cases.entries {
		lo = min(lo, entry.value)
		hi = max(hi, entry.value)
	}
	range := hi - lo + 1
	if range > i64(2 * len(cases.entries)) || range > 4096 {
		return false
	}
	fallback := cases.has_default ? cases.default_label : end
	table := X86JumpTable{
		label = codegen_label(f.c, "switch.table"),
		targets = make([]string, int(range)),
	}
	for &target in table.targets {
		target = fallback
	}
	for entry in cases.entries {
		table.targets[int(entry.value - lo)] = entry.label
	}
	// The value is moved down by the smallest case; a value below it wraps to a
	// large unsigned number, so one unsigned comparison catches both ends.
	if lo >= -2147483648 && lo <= 2147483647 {
		x86_emit(f, "subq $%d, %%rax", lo)
	} else {
		x86_emit(f, "movq $%d, %%rcx", lo)
		x86_emit(f, "subq %%rcx, %%rax")
	}
	x86_emit(f, "cmpq $%d, %%rax", range)
	x86_emit(f, "jae %s", fallback)
	x86_emit(f, "leaq %s(%%rip), %%rcx", table.label)
	x86_emit(f, "jmp *(%%rcx,%%rax,8)")
	append(&f.jump_tables, table)
	return true
}

// X86JumpTable is one table a dense switch jumps through: the label it is written
// under, and the label of each value from the smallest case to the largest.
X86JumpTable :: struct {
	label:   string,
	targets: []string,
}

// x86_emit_jump_tables writes the tables the switches of the file jump through.
@(private = "file")
x86_emit_jump_tables :: proc(f: ^X86) {
	if len(f.jump_tables) == 0 {
		return
	}
	strings.write_string(f.b, "\t.section .rodata\n")
	for table in f.jump_tables {
		strings.write_string(f.b, "\t.align 8\n")
		x86_label_line(f, table.label)
		for target in table.targets {
			fmt.sbprintf(f.b, "\t.quad %s\n", target)
		}
	}
}

// x86_symbol_label is the assembly label of an object: the name it is emitted
// under, which is a name of its own for an object declared static in a block.
x86_symbol_label :: proc(f: ^X86, symbol: SymbolId) -> string {
	if f.c.sema.symbols[symbol].block_static {
		return pool_string(f.c.pool, f.c.sema.symbols[symbol].link_name)
	}
	return pool_string(f.c.pool, f.c.sema.symbols[symbol].name)
}

// x86_static_local_init is the initializer of a static object declared in a block,
// found by the symbol's declaration.
x86_static_local_init :: proc(f: ^X86, symbol: SymbolId) -> NodeId {
	if init, known := f.static_local_inits[symbol]; known {
		return init
	}
	return NULL_NODE
}

@(private = "file")
x86_emit_file :: proc(f: ^X86) {
	unit := f.c.ast.nodes[f.c.ast.root].data.(TranslationUnit)
	for decl in ast_list(f.c.ast, unit.decls) {
		#partial switch data in f.c.ast.nodes[decl].data {
		case FunctionDef:
			x86_function(f, data)
		case Declaration:
			x86_global_declaration(f, data)
		}
	}
	x86_emit_static_locals(f)
}

// x86_emit_strings writes the string literals and floating point constants the
// program used, in the order it first used them: the same file gives the same
// bytes every run.
@(private = "file")
x86_emit_strings :: proc(f: ^X86) {
	if len(f.c.float_order) == 0 && len(f.c.string_order) == 0 {
		return
	}
	strings.write_string(f.b, "\t.section .rodata\n")
	for bits in f.c.float_order {
		x86_label_line(f, f.c.float_labels[bits])
		fmt.sbprintf(f.b, "\t.quad 0x%x\n", bits)
	}
	for text in f.c.string_order {
		x86_label_line(f, f.c.string_labels[text])
		strings.write_string(f.b, "\t.string \"")
		x86_escape(f.b, text)
		strings.write_string(f.b, "\"\n")
	}
}

// x86_escape writes a string as the bytes of a .string directive, escaping what
// the assembler reads as something else.
@(private = "file")
x86_escape :: proc(b: ^strings.Builder, text: string) {
	for i := 0; i < len(text); i += 1 {
		switch text[i] {
		case '"':
			strings.write_string(b, "\\\"")
		case '\\':
			strings.write_string(b, "\\\\")
		case '\n':
			strings.write_string(b, "\\n")
		case '\t':
			strings.write_string(b, "\\t")
		case:
			if text[i] < 0x20 || text[i] >= 0x7f {
				fmt.sbprintf(b, "\\%03o", text[i])
			} else {
				strings.write_byte(b, text[i])
			}
		}
	}
}

// ---------------------------------------------------------------------------
// Functions
// ---------------------------------------------------------------------------

@(private = "file")
x86_function :: proc(f: ^X86, function: FunctionDef) {
	name, has_name := declarator_name(f.c.ast, f.c.pool, function.declarator)
	if !has_name {
		return
	}
	f.result_type = x86_function_return_type(f, function)
	label := pool_string(f.c.pool, name)
	// A global variable may have switched the section.
	strings.write_string(f.b, "\t.text\n")
	if function.specs.storage != .Static {
		strings.write_string(f.b, "\t.globl ")
		strings.write_string(f.b, label)
		strings.write_byte(f.b, '\n')
	}
	x86_label_line(f, label)
	f.return_label = codegen_label(f.c, "return")
	clear(&f.frame)
	// The objects placed at run time belong to one function too, so the list of
	// them is emptied here as well.
	clear(&f.over_aligned)
	// Labels belong to one function, so the names are worked out again for each.
	clear(&f.jumps)
	f.frame_size = 0
	f.vararg_save = 0
	f.named_integers = 0
	f.named_floats = 0
	// The slot of the hidden return pointer belongs to one function too: a
	// function that hands back a big aggregate sets it, and the next one must
	// not take the first integer register as that pointer because of it.
	f.return_pointer_slot = 0
	x86_allocate_frame(f, function)
	x86_emit(f, "pushq %%rbp")
	x86_emit(f, "movq %%rsp, %%rbp")
	if f.frame_size > 0 {
		x86_emit(f, "subq $%d, %%rsp", f.frame_size)
	}
	if f.return_pointer_slot > 0 {
		x86_emit(f, "movq %%rdi, -%d(%%rbp)", f.return_pointer_slot)
	}
	x86_spill_parameters(f, function)
	if f.vararg_save > 0 {
		x86_vararg_save(f)
	}
	x86_align_locals(f)
	x86_statement(f, function.body)
	// Reaching the } that ends main returns 0 (5.1.2.2.3), so what the last
	// statement happened to leave in %eax is not good enough. A body that ends
	// with a return has already jumped to the label below.
	if pool_string(f.c.pool, name) == "main" {
		x86_emit(f, "xorl %%eax, %%eax")
	}
	x86_label_line(f, f.return_label)
	x86_emit(f, "movq %%rbp, %%rsp")
	x86_emit(f, "popq %%rbp")
	x86_emit(f, "ret")
}

// X86_STACK_ALIGNMENT is the alignment the stack itself gives an object, which is
// what the ABI promises at a call.
X86_STACK_ALIGNMENT :: 16

// X86OverAligned is the place in the frame an object that asks for a stricter
// alignment than the stack gives is kept: the low byte of the room reserved for it,
// and the alignment its address has to have.
X86OverAligned :: struct {
	storage:   u64,
	alignment: u64,
}

// x86_local_operand is the memory operand a local's slot is named by: the frame
// pointer and the slot's offset, or the address the slot holds when the object had
// to be placed at run time, which is loaded into reg first.
x86_local_operand :: proc(f: ^X86, symbol: SymbolId, reg: string) -> string {
	if _, is_aligned := f.over_aligned[symbol]; is_aligned {
		x86_emit(f, "movq -%d(%%rbp), %s", f.frame[symbol], reg)
		return fmt.tprintf("(%s)", reg)
	}
	return fmt.tprintf("-%d(%%rbp)", f.frame[symbol])
}

// x86_local_address leaves the address of a local in reg.
x86_local_address :: proc(f: ^X86, symbol: SymbolId, reg: string) {
	if _, is_aligned := f.over_aligned[symbol]; is_aligned {
		x86_emit(f, "movq -%d(%%rbp), %s", f.frame[symbol], reg)
		return
	}
	x86_emit(f, "leaq -%d(%%rbp), %s", f.frame[symbol], reg)
}

// x86_align_locals works out the address of every object that asks for a stricter
// alignment than the stack gives, and leaves it in the slot the object is named by:
// the room in the frame is rounded up to the alignment while the function runs, so
// the object lands on the boundary whatever %rbp turned out to be (6.7.5).
x86_align_locals :: proc(f: ^X86) {
	for symbol, aligned in f.over_aligned {
		x86_emit(f, "leaq -%d(%%rbp), %%rax", aligned.storage)
		x86_emit(f, "addq $%d, %%rax", aligned.alignment - 1)
		x86_emit(f, "andq $-%d, %%rax", aligned.alignment)
		x86_emit(f, "movq %%rax, -%d(%%rbp)", f.frame[symbol])
	}
}

// x86_allocate_frame gives every object of the function a slot in the frame, and
// a result slot to every call that returns an aggregate.
@(private = "file")
x86_allocate_frame :: proc(f: ^X86, function: FunctionDef) {
	// The register save area comes first so that it starts on a sixteen byte
	// boundary, which is what movaps needs and what the ABI promises.
	if x86_function_is_variadic(f, function) {
		f.vararg_save = x86_allocate_bytes(f, X86_VARARG_SAVE)
	}
	x86_allocate_parameters(f, function.declarator)
	x86_allocate_statements(f, function.body)
	if result := x86_function_result(f, function); result > 0 && !x86_aggregate_in_registers(result) {
		f.return_pointer_slot = x86_allocate_bytes(f, 8)
	}
	x86_scan_statement(f, function.body)
	// A spare area for the long double slots the scan did not foresee: they are
	// taken from here rather than from below the stack pointer, where a call would
	// write over them.
	f.spare_start = x86_allocate_bytes(f, X86_SPARE_BYTES)
	f.spare_used = 0
	// Keep the stack 16 byte aligned, which the ABI wants at a call.
	f.frame_size = align_up(f.frame_size, 16)
}

// x86_function_return_type is the type a return statement of this function
// converts its value to, or TYPE_NONE when there is no function.
@(private = "file")
x86_function_return_type :: proc(f: ^X86, function: FunctionDef) -> TypeId {
	symbol := x86_symbol_of(f, function.declarator)
	if symbol == NO_SYMBOL {
		return TYPE_NONE
	}
	types := &f.c.pool.types
	function_type := type_strip_atomic(types, f.c.sema.symbols[symbol].type)
	data, is_function := types_get(types, function_type).data.(FunctionType)
	if !is_function {
		return TYPE_NONE
	}
	return data.result
}

// x86_function_result is the size of the aggregate the function hands back, or 0
// when it returns a number or nothing.
@(private = "file")
x86_function_result :: proc(f: ^X86, function: FunctionDef) -> int {
	symbol := x86_symbol_of(f, function.declarator)
	if symbol == NO_SYMBOL {
		return 0
	}
	types := &f.c.pool.types
	function_type := type_strip_atomic(types, f.c.sema.symbols[symbol].type)
	data, is_function := types_get(types, function_type).data.(FunctionType)
	if !is_function {
		return 0
	}
	return x86_by_value_size(f, data.result)
}

// x86_allocate_parameters gives the parameters of the function slots, which
// x86_spill_parameters fills from the registers.
@(private = "file")
x86_allocate_parameters :: proc(f: ^X86, declarator: NodeId) {
	declarators: [dynamic]NodeId
	defer delete(declarators)
	x86_parameter_declarators(f, declarator, &declarators)
	for parameter in declarators {
		if symbol := x86_parameter_symbol(f, parameter); symbol != NO_SYMBOL {
			x86_allocate_slot(f, symbol, parameter)
		}
	}
}

// x86_parameter_declarators lists where each parameter of a function is declared,
// in order: the declarators of the usual parameter list, or the identifiers of an
// old style (K&R) definition.
@(private = "file")
x86_parameter_declarators :: proc(f: ^X86, declarator: NodeId, out: ^[dynamic]NodeId) {
	node := sema_function_declarator(f.c.sema, declarator)
	if node == NULL_NODE {
		return
	}
	function := f.c.ast.nodes[node].data.(FuncDeclarator)
	for param in ast_list(f.c.ast, function.params) {
		append(out, f.c.ast.nodes[param].data.(ParamDecl).declarator)
	}
	for name in ast_list(f.c.ast, function.old_names) {
		append(out, name)
	}
}

// x86_parameter_symbol is the symbol a parameter was declared as. An old style
// parameter is declared by the name in its list, not by a declarator.
@(private = "file")
x86_parameter_symbol :: proc(f: ^X86, declared: NodeId) -> SymbolId {
	if _, is_name := f.c.ast.nodes[declared].data.(Name); !is_name {
		return x86_symbol_of(f, declared)
	}
	for &symbol, id in f.c.sema.symbols {
		if symbol.decl == declared {
			return SymbolId(id)
		}
	}
	return NO_SYMBOL
}

// x86_is_vla reports whether a symbol is a variable length array, whose size is
// only known while the function runs.
x86_is_vla :: proc(f: ^X86, symbol: SymbolId) -> bool {
	return x86_is_vla_type(f, f.c.sema.symbols[symbol].type)
}

// x86_is_vla_type says whether a type is a variable length array, or holds one as
// its element, which is what makes its size a value worked out while the program
// runs rather than a number (6.5.3.4, 6.7.5.2).
x86_is_vla_type :: proc(f: ^X86, type_id: TypeId) -> bool {
	types := &f.c.pool.types
	array, is_array := types_get(types, type_strip_atomic(types, type_id)).data.(ArrayType)
	if !is_array {
		return false
	}
	return array.kind == .Variable || x86_is_vla_type(f, array.element)
}

// x86_type_size_expr leaves the byte size of a type in %rax. The size of an array
// of a bound that is only known while the program runs is that bound times the
// size of an element, and an element may be an array of its own.
x86_type_size_expr :: proc(f: ^X86, type_id: TypeId) {
	types := &f.c.pool.types
	value := type_strip_atomic(types, type_id)
	if !x86_is_vla_type(f, value) {
		x86_emit(f, "movq $%d, %%rax", type_size(types, value))
		return
	}
	array := types_get(types, value).data.(ArrayType)
	if array.kind != .Variable {
		// A fixed array of an element whose size is a value: the count is a number.
		x86_type_size_expr(f, array.element)
		x86_emit(f, "imulq $%d, %%rax", array.count)
		return
	}
	x86_expr(f, array.bound)
	x86_emit(f, "pushq %%rax")
	x86_type_size_expr(f, array.element)
	x86_emit(f, "popq %%rcx")
	x86_emit(f, "imulq %%rcx, %%rax")
}

// x86_scale_by_type multiplies the count in %rcx by the size of an element type,
// which is a value worked out while the program runs when the element is a
// variable length array.
x86_scale_by_type :: proc(f: ^X86, element: TypeId) {
	if x86_is_vla_type(f, element) {
		x86_emit(f, "pushq %%rax")
		x86_type_size_expr(f, element)
		x86_emit(f, "movq %%rax, %%rdx")
		x86_emit(f, "popq %%rax")
		x86_emit(f, "imulq %%rdx, %%rcx")
		return
	}
	step := type_size(&f.c.pool.types, element)
	if step != 1 {
		x86_emit(f, "imulq $%d, %%rcx", step)
	}
}

// x86_vla_bound is the expression that gives the length of a VLA declarator.
x86_vla_bound :: proc(f: ^X86, declarator: NodeId) -> NodeId {
	inner := declarator
	for {
		data, ok := f.c.ast.nodes[inner].data.(Declarator)
		if !ok || data.direct == NULL_NODE {
			return NULL_NODE
		}
		#partial switch direct in f.c.ast.nodes[data.direct].data {
		case ArrayDeclarator:
			return direct.size
		case IdentDeclarator, ParenDeclarator:
			inner = data.direct
		case:
			return NULL_NODE
		}
	}
}

// x86_allocate_statements walks the statements and gives a slot to every object
// the block declares.
@(private = "file")
x86_allocate_statements :: proc(f: ^X86, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in f.c.ast.nodes[stmt].data {
	case CompoundStmt:
		for item in ast_list(f.c.ast, data.items) {
			#partial switch inner in f.c.ast.nodes[item].data {
			case Declaration:
				x86_allocate_declaration(f, inner)
			case:
				x86_allocate_statements(f, item)
			}
		}
	case IfStmt:
		x86_allocate_statements(f, data.then_body)
		x86_allocate_statements(f, data.else_body)
	case SwitchStmt:
		x86_allocate_statements(f, data.body)
	case WhileStmt:
		x86_allocate_statements(f, data.body)
	case DoWhileStmt:
		x86_allocate_statements(f, data.body)
	case ForStmt:
		// The init of a for is a declaration or an expression, and "for (;;)" has
		// none at all.
		if data.init != NULL_NODE {
			#partial switch init in f.c.ast.nodes[data.init].data {
			case Declaration:
				x86_allocate_declaration(f, init)
			}
		}
		x86_allocate_statements(f, data.body)
	case LabeledStmt:
		x86_allocate_statements(f, data.body)
	case CaseStmt:
		x86_allocate_statements(f, data.body)
	case DefaultStmt:
		x86_allocate_statements(f, data.body)
	}
}

@(private = "file")
x86_allocate_declaration :: proc(f: ^X86, declaration: Declaration) {
	for item in ast_list(f.c.ast, declaration.items) {
		init_declarator := f.c.ast.nodes[item].data.(InitDeclarator)
		symbol := x86_symbol_of(f, init_declarator.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		if x86_is_vla(f, symbol) {
			// The object is not in the frame: the frame holds its address, and the
			// byte size that sizeof and the declaration itself need.
			f.frame[symbol] = x86_allocate_bytes(f, 8)
			f.vla_sizes[symbol] = x86_allocate_bytes(f, 8)
			continue
		}
		if f.c.sema.symbols[symbol].static_storage {
			// An object with static storage duration is not in the frame: one
			// declared here lives in .data or .bss (6.2.4p3), and one declared at
			// file scope and named by an extern declaration here is already there.
			if f.c.sema.symbols[symbol].block_static {
				append(&f.static_locals, symbol)
				// The initial value is written out with the object, and the
				// declaration is the only place it is: the symbol keeps the
				// declarator, not the declaration it stands in.
				f.static_local_inits[symbol] = init_declarator.init
			}
			continue
		}
		x86_allocate_slot(f, symbol, init_declarator.declarator)
	}
}

// x86_allocate_slot gives one object its place in the frame.
@(private = "file")
x86_allocate_slot :: proc(f: ^X86, symbol: SymbolId, declarator: NodeId) {
	size := type_size(&f.c.pool.types, f.c.sema.symbols[symbol].type)
	size = align_up(max(size, 1), X86_SLOT)
	types := &f.c.pool.types
	alignment := max(max(f.c.sema.symbols[symbol].alignment, type_align(types, f.c.sema.symbols[symbol].type)), u64(X86_SLOT))
	// A slot starts at -frame_size, so its offset is what has to be a multiple of
	// the alignment the object asked for, and %rbp is sixteen byte aligned. An
	// object that asks for more than that is placed while the function runs: the
	// frame holds the room, a slot holds the address, and the prologue works it
	// out from the frame pointer (6.7.5).
	if alignment > X86_STACK_ALIGNMENT {
		address := x86_allocate_bytes(f, 8)
		storage := x86_allocate_bytes(f, size + alignment)
		f.frame[symbol] = address
		f.over_aligned[symbol] = X86OverAligned{storage = storage, alignment = alignment}
		return
	}
	f.frame_size = align_up(f.frame_size + size, alignment)
	f.frame[symbol] = f.frame_size
	_ = declarator
}

// x86_symbol_of is the symbol a declarator declares.
x86_symbol_of :: proc(f: ^X86, declarator: NodeId) -> SymbolId {
	name, ok := declarator_name(f.c.ast, f.c.pool, declarator)
	if !ok {
		return NO_SYMBOL
	}
	for &symbol, id in f.c.sema.symbols {
		if symbol.name == name && symbol.decl == declarator {
			return SymbolId(id)
		}
	}
	// A declaration that repeats another one has a declarator of its own, while the
	// symbol is the one the first declaration made.
	for &symbol, id in f.c.sema.symbols {
		if symbol.name == name && (symbol.kind == .Variable || symbol.kind == .Function) {
			return SymbolId(id)
		}
	}
	return NO_SYMBOL
}

// ParameterState is where the parameters of a function are read from: the next
// integer register, the next floating point register, and the next byte of the
// stack arguments, which start above the return address and the saved frame
// pointer.
@(private = "file")
ParameterState :: struct {
	integers: int,
	floats:   int,
	stack:    int,
}

@(private = "file")
x86_spill_parameters :: proc(f: ^X86, function: FunctionDef) {
	declarators: [dynamic]NodeId
	defer delete(declarators)
	x86_parameter_declarators(f, function.declarator, &declarators)
	// A function that hands back a big aggregate was given the address to write it
	// in as its first integer argument, so its own arguments start one register
	// later.
	state := ParameterState{stack = 16, integers = f.return_pointer_slot > 0 ? 1 : 0}
	for parameter in declarators {
		if symbol := x86_parameter_symbol(f, parameter); symbol != NO_SYMBOL {
			x86_spill_parameter(f, symbol, &state)
		}
	}
	// A va_list starts where the named parameters left off.
	f.named_integers = state.integers
	f.named_floats = state.floats
}

// x86_spill_parameter stores one parameter in its slot, from the register or the
// stack place the ABI gives it.
@(private = "file")
x86_spill_parameter :: proc(f: ^X86, symbol: SymbolId, state: ^ParameterState) {
	type_id := f.c.sema.symbols[symbol].type
	if x86_is_long_double(&f.c.pool.types, type_id) {
		// A long double arrives on the stack, on a sixteen byte boundary.
		state.stack = int(align_up(u64(state.stack), 16))
		slot := int(f.frame[symbol])
		// The bytes go through %r10, which carries no argument: %rcx holds the
		// fourth integer argument and is still needed by a later parameter.
		x86_emit(f, "movq %d(%%rbp), %%r10", state.stack)
		x86_emit(f, "movq %%r10, -%d(%%rbp)", slot)
		x86_emit(f, "movq %d(%%rbp), %%r10", state.stack + 8)
		x86_emit(f, "movq %%r10, -%d(%%rbp)", slot - 8)
		state.stack += 16
		return
	}
	if size := x86_by_value_size(f, type_id); size > 0 {
		x86_spill_aggregate(f, symbol, size, state)
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) && state.floats < len(X86_FLOAT_ARG_REGS) {
		register := X86_FLOAT_ARG_REGS[state.floats]
		if type_size(&f.c.pool.types, type_id) == 4 {
			// A float parameter arrives as a float in the low half of its register,
			// so it goes into the slot as it is, with no rounding (3.2.3).
			x86_emit(f, "movss %s, %s", register, x86_local_operand(f, symbol, "%r10"))
		} else {
			x86_emit(f, "movsd %s, %%xmm0", register)
			x86_store_float_local(f, type_id, symbol)
		}
		state.floats += 1
		return
	}
	if x86_is_float(&f.c.pool.types, type_id) {
		// Past the eight vector registers a floating point argument travels on the
		// stack like the others, and it must not be read out of an integer register
		// (3.5.7).
		x86_emit(f, "movsd %d(%%rbp), %%xmm0", state.stack)
		state.stack += 8
		if type_size(&f.c.pool.types, type_id) == 4 {
			x86_emit(f, "cvtsd2ss %%xmm0, %%xmm0")
			x86_emit(f, "movss %%xmm0, %s", x86_local_operand(f, symbol, "%r10"))
		} else {
			x86_store_float_local(f, type_id, symbol)
		}
		return
	}
	if state.integers < len(X86_ARG_REGS) {
		x86_emit(f, "movq %s, %%rax", X86_ARG_REGS[state.integers])
		state.integers += 1
	} else {
		x86_emit(f, "movq %d(%%rbp), %%rax", state.stack)
		state.stack += 8
	}
	x86_store_local(f, type_id, symbol)
}

// x86_spill_aggregate stores an aggregate parameter: one eightbyte from each
// register it came in, or its bytes copied down from the stack of the caller.
@(private = "file")
x86_spill_aggregate :: proc(f: ^X86, symbol: SymbolId, size: int, state: ^ParameterState) {
	slot := int(f.frame[symbol])
	type_id := f.c.sema.symbols[symbol].type
	// Each eightbyte comes in the next register of its own class, so the members
	// that hold floating point values come from the SSE registers and the rest from
	// the integer ones (3.5.7).
	floating: [2]bool
	count := va_arg_eightbytes(&f.c.pool.types, type_id, &floating)
	sse := 0
	for k in 0 ..< max(count, 0) {
		if floating[k] {
			sse += 1
		}
	}
	// An eightbyte of the SSE class takes a vector register, not an integer one, so
	// the two classes are counted apart (3.5.7).
	if count >= 0 && state.integers + count - sse <= len(X86_ARG_REGS) && state.floats + sse <= len(X86_FLOAT_ARG_REGS) {
		for k in 0 ..< count {
			if floating[k] {
				x86_emit(f, "movsd %s, -%d(%%rbp)", X86_FLOAT_ARG_REGS[state.floats], slot - k * 8)
				state.floats += 1
				continue
			}
			x86_emit(f, "movq %s, -%d(%%rbp)", X86_ARG_REGS[state.integers], slot - k * 8)
			state.integers += 1
		}
		return
	}
	// A slot holds the object from its low byte at -slot upward, so byte k of the
	// object is at -(slot - k). The bytes are copied one at a time because the
	// size need not be a multiple of eight and the last bytes must not be read
	// from past the argument.
	for k in 0 ..< size {
		x86_emit(f, "movb %d(%%rbp), %%al", state.stack + k)
		x86_emit(f, "movb %%al, -%d(%%rbp)", slot - k)
	}
	// An argument takes whole eightbytes of the area, which is what the caller
	// leaves for it, so the next one starts where the caller put it.
	state.stack += int(align_up(u64(size), 8))
}

// ---------------------------------------------------------------------------
// Aggregates passed by value (System V ABI 3.2.3)
// ---------------------------------------------------------------------------

// X86_BY_VALUE_MAX is the largest aggregate the ABI passes in registers: two
// eightbytes. A bigger one goes on the stack whole.
X86_BY_VALUE_MAX :: 16

// x86_by_value_size is the size of an aggregate passed by value, in whole
// eightbytes, and 0 for anything else: a number, a pointer, an array or a
// function, which decay to a pointer before a call sees them.
x86_by_value_size :: proc(f: ^X86, type_id: TypeId) -> int {
	types := &f.c.pool.types
	value := type_strip_atomic(types, type_id)
	// A complex value is two reals, so it travels as an address the way a record
	// does rather than in a register.
	_, is_record := types_get(types, value).data.(RecordType)
	if is_record || x86_is_complex(types, value) {
		return int(align_up(type_size(types, value), 8))
	}
	// A long double is 80 bits wide, so it lives in memory too, and an expression
	// of that type is the address of the object that holds it.
	if x86_is_long_double(types, value) {
		return int(align_up(type_size(types, value), 8))
	}
	return 0
}

// x86_x87_aggregate says whether an aggregate is one that holds nothing but a long
// double: class X87, which the ABI hands back on the x87 stack and hands over in
// memory (3.2.3).
x86_x87_aggregate :: proc(f: ^X86, type_id: TypeId) -> bool {
	return x86_x87_leaf(&f.c.pool.types, type_id)
}

// x86_x87_leaf says whether a type is one long double, or an aggregate that holds
// nothing but one: a struct of a single long double, or of a single array of one,
// is class X87 as well (3.2.3).
x86_x87_leaf :: proc(types: ^Types, type_id: TypeId) -> bool {
	value := type_strip_atomic(types, type_id)
	if x86_is_long_double(types, value) {
		return true
	}
	#partial switch data in types_get(types, value).data {
	case RecordType:
		fields := types_fields(types, data)
		if len(fields) == 0 {
			return false
		}
		// Every member of a union starts at the same place, so a union of long
		// doubles is one long double as well.
		if types_record(types, data).kind == .Union {
			for field in fields {
				if !x86_x87_leaf(types, field.type) {
					return false
				}
			}
			return true
		}
		return len(fields) == 1 && x86_x87_leaf(types, fields[0].type)
	case ArrayType:
		return data.count == 1 && x86_x87_leaf(types, data.element)
	}
	return false
}

// x86_by_value_registers says how many integer registers an aggregate of this
// size takes, and false when it goes on the stack instead. The ABI puts the
// eightbytes of a struct that holds only floats in the SSE registers; this
// backend moves every eightbyte in an integer register, and both sides of a call
// are built here, so the two sides agree on the bits either way.
x86_by_value_registers :: proc(size: int) -> (count: int, ok: bool) {
	if size > X86_BY_VALUE_MAX {
		return 0, false
	}
	return size / 8, true
}

// x86_aggregate_in_registers says whether an aggregate of this size comes back
// from a call in registers, which the ABI does for up to two eightbytes: the
// first in %rax, the second in %rdx. A bigger one comes back in the object the
// caller pointed at, its address in %rdi at the call and in %rax on return.
x86_aggregate_in_registers :: proc(size: int) -> bool {
	return size <= X86_BY_VALUE_MAX
}

// x86_allocate_bytes gives the frame size more bytes and returns the offset of
// the low byte of that space below %rbp, the way a slot is addressed.
@(private = "file")
x86_allocate_bytes :: proc(f: ^X86, size: u64) -> u64 {
	f.frame_size += align_up(max(size, 1), X86_SLOT)
	return f.frame_size
}

// x86_reserve_return_slot gives a call that returns an aggregate a place in the
// frame for the result. It happens while the frame is being laid out, before the
// prologue is written: the stack pointer is lowered once, so a slot made up
// during the body would be below it, where the next call may write.
@(private = "file")
x86_reserve_return_slot :: proc(f: ^X86, node: NodeId) {
	x86_reserve_temp(f, node, x86_by_value_size(f, f.c.ast.nodes[node].type))
}

// x86_reserve_temp gives a node that has to live in the frame a slot: the result
// of a call, or the object a compound literal stands for. It happens while the
// frame is being laid out, before the prologue is written: the stack pointer is
// lowered once, so a slot made up during the body would be below it, where the
// next call may write.
x86_reserve_temp :: proc(f: ^X86, node: NodeId, size: int) -> u64 {
	if size == 0 {
		return 0
	}
	f.temp_slots[node] = x86_allocate_bytes(f, u64(size))
	return f.temp_slots[node]
}

// x86_scan_statement walks a statement and reserves a result slot for every call
// in it that returns an aggregate.
@(private = "file")
x86_scan_statement :: proc(f: ^X86, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in f.c.ast.nodes[stmt].data {
	case CompoundStmt:
		for item in ast_list(f.c.ast, data.items) {
			x86_scan_statement(f, item)
		}
	case Declaration:
		for item in ast_list(f.c.ast, data.items) {
			x86_scan_expression(f, f.c.ast.nodes[item].data.(InitDeclarator).init)
		}
	case ExprStmt:
		x86_scan_expression(f, data.expr)
	case IfStmt:
		x86_scan_expression(f, data.cond)
		x86_scan_statement(f, data.then_body)
		x86_scan_statement(f, data.else_body)
	case SwitchStmt:
		x86_scan_expression(f, data.cond)
		x86_scan_statement(f, data.body)
	case WhileStmt:
		x86_scan_expression(f, data.cond)
		x86_scan_statement(f, data.body)
	case DoWhileStmt:
		x86_scan_statement(f, data.body)
		x86_scan_expression(f, data.cond)
	case ForStmt:
		x86_scan_statement(f, data.init) // a Declaration, or an expression
		x86_scan_expression(f, data.cond)
		x86_scan_expression(f, data.step)
		x86_scan_statement(f, data.body)
	case ReturnStmt:
		x86_scan_expression(f, data.value)
	case CaseStmt:
		x86_scan_expression(f, data.value)
		x86_scan_statement(f, data.body)
	case DefaultStmt:
		x86_scan_statement(f, data.body)
	case LabeledStmt:
		x86_scan_statement(f, data.body)
	case StaticAssert:
		x86_scan_expression(f, data.cond)
	}
}

// x86_reserve_complex gives an expression whose value is complex the frame slot
// its two reals are built in.
@(private = "file")
x86_reserve_complex :: proc(f: ^X86, node: NodeId) {
	if x86_is_complex(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_reserve_temp(f, node, 2 * X86_SLOT)
	}
}

// x86_reserve_complex_operand gives a real value that stands in for a complex one
// a slot of its own: building its two halves needs somewhere to put them. The
// value is converted when the expression is complex, or when the value it is
// combined with is: the type of a comparison is int, so the sides of one are the
// only place that says whether a real is being turned into a complex value.
@(private = "file")
x86_reserve_complex_operand :: proc(f: ^X86, owner: NodeId, value: NodeId, other: NodeId) {
	types := &f.c.pool.types
	if value == NULL_NODE || x86_is_complex(types, f.c.ast.nodes[value].type) {
		return
	}
	if x86_is_complex(types, f.c.ast.nodes[owner].type) {
		x86_reserve_temp(f, value, 2 * X86_SLOT)
		return
	}
	if other != NULL_NODE && x86_is_complex(types, f.c.ast.nodes[other].type) {
		x86_reserve_temp(f, value, 2 * X86_SLOT)
	}
}

// x86_scan_expression walks an expression and reserves a result slot for every
// call in it that returns an aggregate.
@(private = "file")
x86_scan_expression :: proc(f: ^X86, node: NodeId) {
	if node == NULL_NODE {
		return
	}
	// An aggregate read out of a va_list is copied into a slot of the frame, since
	// the save area keeps each register in a slot of its own and the eightbytes of
	// the value are not next to each other there.
	if _, is_va_arg := f.c.ast.nodes[node].data.(VaArgExpr); is_va_arg {
		type_id := f.c.ast.nodes[node].type
		if type_id != TYPE_NONE && x86_by_value_size(f, type_id) > 0 {
			#partial switch _ in types_get(&f.c.pool.types, type_strip_atomic(&f.c.pool.types, type_id)).data {
			case RecordType, ComplexType:
				x86_reserve_temp(f, node, x86_by_value_size(f, type_id))
			}
		}
	}
	// A long double expression works in a slot of its own, so every one of them
	// gets that slot before the prologue is written. The sides of such an
	// expression get one too, since a value of another type is widened into it
	// before the x87 stack takes it.
	if x86_is_long_double(&f.c.pool.types, f.c.ast.nodes[node].type) {
		x86_reserve_temp(f, node, 16)
		#partial switch data in f.c.ast.nodes[node].data {
		case BinaryExpr:
			x86_reserve_operand(f, data.left)
			x86_reserve_operand(f, data.right)
		case AssignExpr:
			x86_reserve_operand(f, data.value)
		case CastExpr:
			x86_reserve_operand(f, data.operand)
		case UnaryExpr:
			x86_reserve_operand(f, data.operand)
		}
	}
	#partial switch data in f.c.ast.nodes[node].data {
	case ParenExpr:
		x86_scan_expression(f, data.inner)
	case IndexExpr:
		x86_scan_expression(f, data.array)
		x86_scan_expression(f, data.index)
	case CallExpr:
		x86_reserve_return_slot(f, node)
		// The stack pointer of the call, and the pointer it goes to when what is being
		// called is an expression rather than a name.
		f.stack_slots[node] = x86_allocate_bytes(f, 16)
		// The thing being called may be an expression of its own, such as the call that
		// hands back the function pointer in "pick(1)(4)" (6.5.2.2).
		x86_scan_expression(f, data.callee)
		for arg in ast_list(f.c.ast, data.args) {
			x86_scan_expression(f, arg)
		}
	case MemberExpr:
		x86_scan_expression(f, data.object)
	case UnaryExpr:
		x86_scan_expression(f, data.operand)
		x86_reserve_complex(f, node)
	case SizeofExpr:
		x86_scan_expression(f, data.operand)
	case CastExpr:
		x86_scan_expression(f, data.operand)
		x86_reserve_complex(f, node)
	case BinaryExpr:
		x86_scan_expression(f, data.left)
		x86_scan_expression(f, data.right)
		x86_reserve_complex(f, node)
		x86_reserve_complex_operand(f, node, data.left, data.right)
		x86_reserve_complex_operand(f, node, data.right, data.left)
	case AssignExpr:
		x86_scan_expression(f, data.target)
		x86_scan_expression(f, data.value)
		x86_reserve_complex(f, node)
		x86_reserve_complex_operand(f, node, data.value, NULL_NODE)
	case CondExpr:
		x86_scan_expression(f, data.cond)
		x86_scan_expression(f, data.then_expr)
		x86_scan_expression(f, data.else_expr)
	case CommaExpr:
		for item in ast_list(f.c.ast, data.exprs) {
			x86_scan_expression(f, item)
		}
	case GenericExpr:
		x86_scan_expression(f, data.controlling)
		for assoc in ast_list(f.c.ast, data.associations) {
			x86_scan_expression(f, f.c.ast.nodes[assoc].data.(GenericAssoc).value)
		}
	case CompoundLiteral:
		// The literal is an object in the frame, so it gets a slot before the
		// prologue is written, and its initializer is walked for calls of its own.
		x86_reserve_temp(f, node, int(type_size(&f.c.pool.types, f.c.ast.nodes[node].type)))
		x86_scan_expression(f, data.init)
	case InitList:
		for item in ast_list(f.c.ast, data.items) {
			x86_scan_expression(f, item)
		}
	case InitItem:
		// One item of an initializer list: the value it gives may hold a call, which
		// needs the slot its result goes in before the prologue is written, and so may
		// the index a designator names.
		for designator in ast_list(f.c.ast, data.designators) {
			x86_scan_expression(f, designator)
		}
		x86_scan_expression(f, data.value)
	}
}

// x86_copy_bytes copies size bytes from the address in %r10 to the address in
// %r11, in whole words where it can and a byte at a time at the end, so that
// nothing past either object is read or written.
x86_copy_bytes :: proc(f: ^X86, size: int) {
	offset := 0
	for size - offset >= 8 {
		x86_emit(f, "movq %d(%%r10), %%rcx", offset)
		x86_emit(f, "movq %%rcx, %d(%%r11)", offset)
		offset += 8
	}
	for size - offset >= 4 {
		x86_emit(f, "movl %d(%%r10), %%ecx", offset)
		x86_emit(f, "movl %%ecx, %d(%%r11)", offset)
		offset += 4
	}
	for size - offset >= 2 {
		x86_emit(f, "movw %d(%%r10), %%cx", offset)
		x86_emit(f, "movw %%cx, %d(%%r11)", offset)
		offset += 2
	}
	if size - offset == 1 {
		x86_emit(f, "movb %d(%%r10), %%cl", offset)
		x86_emit(f, "movb %%cl, %d(%%r11)", offset)
	}
}

// ---------------------------------------------------------------------------
// Statements
// ---------------------------------------------------------------------------

x86_statement :: proc(f: ^X86, stmt: NodeId) {
	if stmt == NULL_NODE {
		return
	}
	// The spare area holds the long double and complex temporaries of one statement.
	// A temporary never outlives the statement that made it, so the area is handed
	// out from the start again here; without this a function with many of them ran
	// past the area and wrote over the rest of the frame.
	f.spare_used = 0
	#partial switch data in f.c.ast.nodes[stmt].data {
	case CompoundStmt:
		x86_compound_statement(f, data)
	case Declaration:
		x86_local_declaration(f, data)
	case ExprStmt:
		x86_expr_statement(f, data)
	case IfStmt:
		x86_if(f, data)
	case WhileStmt:
		x86_while(f, data)
	case DoWhileStmt:
		x86_do_while(f, data)
	case ForStmt:
		x86_for(f, data)
	case SwitchStmt:
		x86_switch(f, data)
	case ReturnStmt:
		x86_return(f, data)
	case BreakStmt:
		x86_break(f)
	case ContinueStmt:
		x86_continue(f)
	case GotoStmt:
		x86_goto(f, data)
	case LabeledStmt:
		x86_labeled(f, data)
	case CaseStmt:
		x86_case_body(f, stmt, data.body)
	case DefaultStmt:
		x86_case_body(f, stmt, data.body)
	case StaticAssert:
	}
}

@(private = "file")
x86_compound_statement :: proc(f: ^X86, compound: CompoundStmt) {
	for item in ast_list(f.c.ast, compound.items) {
		x86_statement(f, item)
	}
}

@(private = "file")
x86_expr_statement :: proc(f: ^X86, statement: ExprStmt) {
	if statement.expr != NULL_NODE {
		x86_expr(f, statement.expr)
	}
}

@(private = "file")
x86_break :: proc(f: ^X86) {
	if len(f.breaks) > 0 {
		x86_emit(f, "jmp %s", f.breaks[len(f.breaks) - 1])
	}
}

@(private = "file")
x86_continue :: proc(f: ^X86) {
	if len(f.continues) > 0 {
		x86_emit(f, "jmp %s", f.continues[len(f.continues) - 1])
	}
}

@(private = "file")
x86_goto :: proc(f: ^X86, statement: GotoStmt) {
	x86_emit(f, "jmp %s", x86_jump_label(f, statement.label))
}

@(private = "file")
x86_labeled :: proc(f: ^X86, statement: LabeledStmt) {
	x86_label_line(f, x86_jump_label(f, statement.label))
	x86_statement(f, statement.body)
}

// x86_case_body writes the body of a case or default label. The switch put the
// label itself in front of it.
@(private = "file")
x86_case_body :: proc(f: ^X86, stmt: NodeId, body: NodeId) {
	if label, ok := f.case_labels[stmt]; ok {
		x86_label_line(f, label)
	}
	x86_statement(f, body)
}

// x86_declare_vla makes room for a variable length array on the stack: the bound
// is worked out now, the stack pointer is lowered by the bytes it needs (rounded
// to 16, which keeps later calls aligned), and the address and the byte size are
// kept in the frame slots the declaration was given. C frees a VLA at the end of
// its block (6.5.2.8); this restores the stack when the function returns, so a VLA
// declared inside a loop is not freed between iterations.
@(private = "file")
x86_declare_vla :: proc(f: ^X86, symbol: SymbolId, declarator: NodeId) {
	x86_type_size_expr(f, f.c.sema.symbols[symbol].type)
	// The size the object really has is what sizeof reports (6.5.3.4); the room
	// taken from the stack is that size rounded up, which keeps later calls aligned.
	x86_emit(f, "movq %%rax, -%d(%%rbp)", f.vla_sizes[symbol])
	x86_emit(f, "addq $15, %%rax")
	x86_emit(f, "andq $-16, %%rax")
	x86_emit(f, "subq %%rax, %%rsp")
	x86_emit(f, "movq %%rsp, -%d(%%rbp)", f.frame[symbol])
}

// x86_local_declaration stores the initializer of a local object in its slot.
@(private = "file")
x86_local_declaration :: proc(f: ^X86, declaration: Declaration) {
	for item in ast_list(f.c.ast, declaration.items) {
		init_declarator := f.c.ast.nodes[item].data.(InitDeclarator)
		if symbol := x86_symbol_of(f, init_declarator.declarator); symbol != NO_SYMBOL && x86_is_vla(f, symbol) {
			x86_declare_vla(f, symbol, init_declarator.declarator)
			continue
		}
		if init_declarator.init == NULL_NODE {
			continue
		}
		symbol := x86_symbol_of(f, init_declarator.declarator)
		if symbol == NO_SYMBOL {
			continue
		}
		if f.c.sema.symbols[symbol].block_static {
			// Its value is written into the object itself, once (6.7.8p4).
			continue
		}
		x86_initializer(f, init_declarator.init, f.c.sema.symbols[symbol].type, symbol)
	}
}

// x86_jump_label is the assembly label of a C label.
@(private = "file")
x86_jump_label :: proc(f: ^X86, name: string) -> string {
	if label, ok := f.jumps[name]; ok {
		return label
	}
	label := codegen_label(f.c, "goto_")
	f.jumps[name] = label
	return label
}

@(private = "file")
x86_if :: proc(f: ^X86, statement: IfStmt) {
	else_label := codegen_label(f.c, "else")
	end_label := codegen_label(f.c, "endif")
	x86_condition(f, statement.cond)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz %s", statement.else_body != NULL_NODE ? else_label : end_label)
	x86_statement(f, statement.then_body)
	if statement.else_body != NULL_NODE {
		x86_emit(f, "jmp %s", end_label)
		x86_label_line(f, else_label)
		x86_statement(f, statement.else_body)
	}
	x86_label_line(f, end_label)
}

@(private = "file")
x86_while :: proc(f: ^X86, statement: WhileStmt) {
	start := codegen_label(f.c, "while")
	end := codegen_label(f.c, "endwhile")
	x86_label_line(f, start)
	x86_condition(f, statement.cond)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jz %s", end)
	x86_push_loop(f, end, start)
	x86_statement(f, statement.body)
	x86_pop_loop(f)
	x86_emit(f, "jmp %s", start)
	x86_label_line(f, end)
}

@(private = "file")
x86_do_while :: proc(f: ^X86, statement: DoWhileStmt) {
	start := codegen_label(f.c, "do")
	again := codegen_label(f.c, "dowhile")
	end := codegen_label(f.c, "enddo")
	x86_label_line(f, start)
	x86_push_loop(f, end, again)
	x86_statement(f, statement.body)
	x86_pop_loop(f)
	x86_label_line(f, again)
	x86_condition(f, statement.cond)
	x86_emit(f, "testq %%rax, %%rax")
	x86_emit(f, "jnz %s", start)
	x86_label_line(f, end)
}

@(private = "file")
x86_for :: proc(f: ^X86, statement: ForStmt) {
	start := codegen_label(f.c, "for")
	step := codegen_label(f.c, "forstep")
	end := codegen_label(f.c, "endfor")
	x86_statement(f, statement.init)
	x86_label_line(f, start)
	if statement.cond != NULL_NODE {
		x86_condition(f, statement.cond)
		x86_emit(f, "testq %%rax, %%rax")
		x86_emit(f, "jz %s", end)
	}
	x86_push_loop(f, end, step)
	x86_statement(f, statement.body)
	x86_pop_loop(f)
	x86_label_line(f, step)
	if statement.step != NULL_NODE {
		x86_expr(f, statement.step)
	}
	x86_emit(f, "jmp %s", start)
	x86_label_line(f, end)
}

@(private = "file")
x86_push_loop :: proc(f: ^X86, break_label, continue_label: string) {
	append(&f.breaks, break_label)
	append(&f.continues, continue_label)
}

@(private = "file")
x86_pop_loop :: proc(f: ^X86) {
	pop(&f.breaks)
	pop(&f.continues)
}

@(private = "file")
x86_return :: proc(f: ^X86, statement: ReturnStmt) {
	if statement.value != NULL_NODE {
		// The value is converted to the type of the function as if by assignment
		// (6.8.6.4p3), so an int handed back from a double function arrives as a
		// double rather than as a count in %rax. The conversion comes before the
		// value is placed, since what is handed back is the result type whatever
		// kind of value the body produced.
		value_type := f.c.ast.nodes[statement.value].type
		if f.result_type == TYPE_NONE || value_type == f.result_type {
			if !x86_return_aggregate(f, statement.value) {
				x86_expr(f, statement.value)
			}
		} else if x86_is_long_double(&f.c.pool.types, f.result_type) {
			// A long double comes back on the x87 stack, so the value is brought to
			// that type and left there as the object it lives in (3.2.3).
			x86_long_double_operand(f, statement.value)
			x86_emit(f, "fldt (%%rax)")
		} else if x86_is_bool(&f.c.pool.types, f.result_type) {
			// A _Bool is 1 for any value that is not zero, whatever the kind
			// of value it came from (6.3.1.2).
			x86_condition(f, statement.value)
		} else {
			x86_cast(f, statement.value, statement.value, value_type, f.result_type)
			// A conversion to a complex type leaves the address of the value in %rax,
			// which is handed back the way an aggregate is (3.2.3).
			if x86_by_value_size(f, f.result_type) > 0 {
				_ = x86_return_value(f, f.result_type)
			}
		}
		// A float is handed back in the low half of %xmm0, so the value the body
		// left as a double is rounded to the result type first (3.2.3).
		if f.result_type != TYPE_NONE &&
		   x86_is_float(&f.c.pool.types, f.result_type) &&
		   type_size(&f.c.pool.types, f.result_type) == 4 {
			x86_emit(f, "cvtsd2ss %%xmm0, %%xmm0")
		}
	}
	x86_emit(f, "jmp %s", f.return_label)
}

// x86_return_aggregate hands back an aggregate the way the ABI wants it: in %rax
// and %rdx when it is two eightbytes or less, and in the object the caller
// pointed at otherwise, with that address in %rax. It says whether it did, so
// that the value is not loaded as a number as well.
@(private = "file")
x86_return_aggregate :: proc(f: ^X86, value: NodeId) -> bool {
	value_type := f.c.ast.nodes[value].type
	if x86_by_value_size(f, value_type) == 0 {
		return false
	}
	// A complex value and a long double are already the address of what they hold;
	// anything else has to be an object whose address can be taken.
	if x86_is_long_double(&f.c.pool.types, value_type) {
		x86_long_double_operand(f, value)
	} else if x86_is_complex(&f.c.pool.types, value_type) {
		x86_expr(f, value)
	} else {
		x86_addr(f, value)
	}
	return x86_return_value(f, value_type)
}

// x86_return_value hands back the value of an aggregate type whose address is in
// %rax: in %rax and %rdx when it is two eightbytes or less, on the x87 stack when it
// holds a long double, and in the object the caller pointed at otherwise, with that
// address in %rax. It says whether it did, so that the value is not loaded as a
// number as well.
@(private = "file")
x86_return_value :: proc(f: ^X86, value_type: TypeId) -> bool {
	size := x86_by_value_size(f, value_type)
	if size == 0 {
		return false
	}
	// A long double comes back on the x87 stack, so it is loaded from its object and
	// left there for the caller, which stores it from st(0) (3.2.3).
	if x86_is_long_double(&f.c.pool.types, value_type) {
		x86_emit(f, "fldt (%%rax)")
		return true
	}
	if x86_x87_aggregate(f, value_type) {
		// The value is already the address of the long double it holds, so it is
		// loaded from there and left on the x87 stack for the caller (3.2.3).
		x86_emit(f, "fldt (%%rax)")
		return true
	}
	if x86_aggregate_in_registers(size) {
		// Each eightbyte comes back in the register of its own class: %rax then
		// %rdx for the integer ones, and %xmm0 then %xmm1 for the vector ones
		// (3.2.3).
		floating: [2]bool
		count := va_arg_eightbytes(&f.c.pool.types, value_type, &floating)
		// The first integer eightbyte comes back in %rax, which is where the address
		// of the value is, so the reads go through %r10.
		x86_emit(f, "movq %%rax, %%r10")
		integers, sse := 0, 0
		for k in 0 ..< max(count, 0) {
			if floating[k] {
				x86_emit(f, "movq %d(%%r10), %%xmm%d", 8 * k, sse)
				sse += 1
				continue
			}
			x86_emit(f, "movq %d(%%r10), %s", 8 * k, X86_RESULT_REGS[integers])
			integers += 1
		}
		return true
	}
	x86_emit(f, "movq %%rax, %%r10")
	x86_emit(f, "movq -%d(%%rbp), %%r11", f.return_pointer_slot)
	x86_copy_bytes(f, size)
	x86_emit(f, "movq %%r11, %%rax")
	return true
}

// x86_switch compares the condition with every case label and jumps to the
// matching body, then runs the bodies in order so that a case without a break
// falls into the next one.
@(private = "file")
x86_switch :: proc(f: ^X86, statement: SwitchStmt) {
	end := codegen_label(f.c, "endswitch")
	cases := x86_switch_cases(f, statement.body)
	defer delete(cases.entries)
	x86_expr(f, statement.cond)
	if !x86_switch_jump_table(f, &cases, end) {
		for entry in cases.entries {
			// A comparison takes a thirty two bit immediate at most, so a case value
			// that does not fit in one is put in a register first (3.4.1).
			if entry.value >= -2147483648 && entry.value <= 2147483647 {
				x86_emit(f, "cmpq $%d, %%rax", entry.value)
			} else {
				x86_emit(f, "movq $%d, %%rcx", entry.value)
				x86_emit(f, "cmpq %%rcx, %%rax")
			}
			x86_emit(f, "je %s", entry.label)
		}
		x86_emit(f, "jmp %s", cases.default_label if cases.has_default else end)
	}
	append(&f.breaks, end)
	x86_statement(f, statement.body)
	pop(&f.breaks)
	x86_label_line(f, end)
}

SwitchEntry :: struct {
	value: i64,
	label: string,
}

SwitchCases :: struct {
	entries:       [dynamic]SwitchEntry,
	default_label: string,
	has_default:   bool,
}

// x86_switch_cases gives every case label of a switch body its own label, in
// the order they appear.
@(private = "file")
x86_switch_cases :: proc(f: ^X86, body: NodeId) -> SwitchCases {
	cases: SwitchCases
	cases.entries = make([dynamic]SwitchEntry)
	x86_collect_cases(f, body, &cases)
	return cases
}

@(private = "file")
x86_collect_cases :: proc(f: ^X86, stmt: NodeId, cases: ^SwitchCases) {
	if stmt == NULL_NODE {
		return
	}
	#partial switch data in f.c.ast.nodes[stmt].data {
	case CompoundStmt:
		for item in ast_list(f.c.ast, data.items) {
			x86_collect_cases(f, item, cases)
		}
	case CaseStmt:
		value, ok := sema_constant(f.c.sema, data.value)
		if !ok {
			codegen_error(f.c, data.value, "a case label must be an integer constant")
		}
		label := codegen_label(f.c, "case")
		append(&cases.entries, SwitchEntry{value = value, label = label})
		f.case_labels[stmt] = label
		x86_collect_cases(f, data.body, cases)
	case DefaultStmt:
		label := codegen_label(f.c, "default")
		cases.default_label = label
		cases.has_default = true
		f.case_labels[stmt] = label
		x86_collect_cases(f, data.body, cases)
	case IfStmt:
		x86_collect_cases(f, data.then_body, cases)
		x86_collect_cases(f, data.else_body, cases)
	case WhileStmt:
		x86_collect_cases(f, data.body, cases)
	case DoWhileStmt:
		x86_collect_cases(f, data.body, cases)
	case ForStmt:
		x86_collect_cases(f, data.body, cases)
	case LabeledStmt:
		x86_collect_cases(f, data.body, cases)
	}
}
