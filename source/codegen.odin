package main

import "core:fmt"
import "core:strings"

// Code generation: the last stage. It reads a checked tree (the types of the
// nodes are filled in by sema) and writes the program for one target.
//
// The compiler itself knows nothing about instructions. A backend is a Target:
// a name and one procedure that writes the whole program. Adding a target means
// writing one more file with its emit procedure and listing it in TARGETS,
// which is all it takes for --target to find it.

// A backend. A backend writes the program one of two ways: as text, which is
// assembly the driver hands to the system assembler, or as an object file of its
// own, which the driver links. A backend has one of the two.
Target :: struct {
	name: string,
	// emit writes the program as text, for -S and for the assembler.
	emit: proc(c: ^Codegen),
	// emit_object writes an object file at the given path.
	emit_object: proc(c: ^Codegen, path: string) -> bool,
	// emit_assembly writes the program as text through the backend's own
	// assembler, for -S.
	emit_assembly: proc(c: ^Codegen, out: ^strings.Builder) -> bool,
	// emit_ir writes the program in the backend's own intermediate form, which is
	// what --emit-llvm shows. It is nil for a backend that has none.
	emit_ir: proc(c: ^Codegen, out: ^strings.Builder) -> bool,
}

// The backends the compiler has. A backend is one entry here and one file.
TARGETS: [4]Target
TARGET_COUNT: int
TARGETS_BUILT: bool

// targets_all builds the list of the backends the first time it is asked for.
targets_build :: proc() {
	if TARGETS_BUILT {
		return
	}
	TARGETS_BUILT = true
	TARGETS[0] = {name = "x86_64-linux", emit = x86_64_emit}
	TARGET_COUNT = 1
	when DREAMC_LLVM {
		TARGETS[TARGET_COUNT] = {
			name          = "llvm",
			emit_object   = llvm_target_emit_object,
			emit_assembly = llvm_target_emit_assembly,
			emit_ir       = llvm_target_emit_ir,
		}
		TARGET_COUNT += 1
	}
}

// targets_all is the list of the backends, as a slice.
targets_all :: proc() -> []Target {
	targets_build()
	return TARGETS[:TARGET_COUNT]
}

// The target used when --target is not given: the LLVM backend when the compiler
// was built with it, and the x86-64 one otherwise.
default_target_name :: proc() -> string {
	when DREAMC_LLVM {
		return "llvm"
	}
	return "x86_64-linux"
}

// target_find looks a backend up by the name --target takes.
target_find :: proc(name: string) -> (Target, bool) {
	for target in targets_all() {
		if target.name == name {
			return target, true
		}
	}
	return {}, false
}

// target_names is the list of the backends, for the usage message.
target_names :: proc() -> string {
	b := strings.builder_make(context.temp_allocator)
	for target, i in targets_all() {
		if i > 0 {
			strings.write_string(&b, ", ")
		}
		strings.write_string(&b, target.name)
	}
	return strings.to_string(b)
}

// Codegen is what a backend is given: the tree, the types and the names, and
// the output to write to.
Codegen :: struct {
	ast:    ^Ast,
	pool:   ^Pool,
	diags:  ^Diagnostics,
	sema:   ^Sema,
	target: Target,
	out:    ^strings.Builder,
	// Labels are numbered, one counter for the whole file.
	labels: int,
	// The string literals of the file, by their text, so a literal is written
	// once. The value is the label it was given.
	string_labels: map[string]string,
	// The floating point constants of the file, by their bits, so a constant is
	// written once.
	float_labels: map[u64]string,
	// The same literals and constants in the order they were first used, which is
	// the order the data section lists them in. A map is read in no order at all,
	// so the order is kept here: the same file must give the same bytes every run.
	string_order: [dynamic]string,
	float_order:  [dynamic]u64,
	// The functions and global variables of the file, by name, with the label
	// they are known by.
	functions: map[string]bool,
	globals:   map[string]bool,
	// Set when this file defines main, which is the file that carries the entry
	// point and the thread pointer the whole program shares: a program is many
	// objects, and only one of them may define them.
	defines_main: bool,
	// hosted: the program is linked against a C library that brings the entry
	// point, so the backend writes no _start of its own.
	hosted: bool,
}

// codegen_run writes the program of a checked file with one backend.
codegen_run :: proc(
	ast: ^Ast,
	pool: ^Pool,
	diags: ^Diagnostics,
	sema: ^Sema,
	target: Target,
	out: ^strings.Builder,
	hosted := false,
) {
	c := Codegen{
		ast           = ast,
		pool          = pool,
		diags         = diags,
		sema          = sema,
		target        = target,
		out           = out,
		hosted        = hosted,
		string_labels = make(map[string]string),
		float_labels  = make(map[u64]string),
		string_order  = make([dynamic]string),
		float_order   = make([dynamic]u64),
		functions     = make(map[string]bool),
		globals       = make(map[string]bool),
	}
	defer delete(c.string_labels)
	defer delete(c.float_labels)
	defer delete(c.string_order)
	defer delete(c.float_order)
	defer delete(c.functions)
	defer delete(c.globals)
	codegen_collect_symbols(&c)
	target.emit(&c)
}

// codegen_run_assembly writes the program as text with a backend that has its own
// assembler, which is what -S shows.
codegen_run_assembly :: proc(
	ast: ^Ast,
	pool: ^Pool,
	diags: ^Diagnostics,
	sema: ^Sema,
	target: Target,
	out: ^strings.Builder,
	hosted := false,
) -> bool {
	c := codegen_make(ast, pool, diags, sema, target, hosted)
	c.out = out
	defer codegen_destroy(&c)
	codegen_collect_symbols(&c)
	return target.emit_assembly(&c, out) && diags.error_count == 0
}

// codegen_run_ir writes the program in the intermediate form of a backend that has
// one, which is what --emit-llvm shows.
codegen_run_ir :: proc(
	ast: ^Ast,
	pool: ^Pool,
	diags: ^Diagnostics,
	sema: ^Sema,
	target: Target,
	out: ^strings.Builder,
	hosted := false,
) -> bool {
	c := codegen_make(ast, pool, diags, sema, target, hosted)
	c.out = out
	defer codegen_destroy(&c)
	codegen_collect_symbols(&c)
	return target.emit_ir(&c, out) && diags.error_count == 0
}

// codegen_make is the code generation of one file, with its maps ready.
codegen_make :: proc(ast: ^Ast, pool: ^Pool, diags: ^Diagnostics, sema: ^Sema, target: Target, hosted := false) -> Codegen {
	return Codegen{
		ast           = ast,
		pool          = pool,
		diags         = diags,
		sema          = sema,
		target        = target,
		hosted        = hosted,
		string_labels = make(map[string]string),
		float_labels  = make(map[u64]string),
		string_order  = make([dynamic]string),
		float_order   = make([dynamic]u64),
		functions     = make(map[string]bool),
		globals       = make(map[string]bool),
	}
}

// codegen_destroy frees the maps of a code generation.
codegen_destroy :: proc(c: ^Codegen) {
	delete(c.string_labels)
	delete(c.float_labels)
	delete(c.string_order)
	delete(c.float_order)
	delete(c.functions)
	delete(c.globals)
}

// codegen_run_object writes the program of a checked file as an object file with
// a backend that has its own object writer.
codegen_run_object :: proc(
	ast: ^Ast,
	pool: ^Pool,
	diags: ^Diagnostics,
	sema: ^Sema,
	target: Target,
	path: string,
	hosted := false,
) -> bool {
	c := codegen_make(ast, pool, diags, sema, target, hosted)
	defer codegen_destroy(&c)
	codegen_collect_symbols(&c)
	// A backend that reported an error did not write the program it was asked for,
	// even when it wrote a file.
	return target.emit_object(&c, path) && diags.error_count == 0
}

// codegen_collect_symbols records the functions and the global variables of the
// file, so a name is known to be one or the other when it is used.
codegen_collect_symbols :: proc(c: ^Codegen) {
	unit := c.ast.nodes[c.ast.root].data.(TranslationUnit)
	for decl in ast_list(c.ast, unit.decls) {
		#partial switch data in c.ast.nodes[decl].data {
		case FunctionDef:
			name, ok := declarator_name(c.ast, c.pool, data.declarator)
			if ok {
				c.functions[pool_string(c.pool, name)] = true
				if pool_string(c.pool, name) == "main" {
					c.defines_main = true
				}
			}
		case Declaration:
			for item in ast_list(c.ast, data.items) {
				init_declarator := c.ast.nodes[item].data.(InitDeclarator)
				name, ok := declarator_name(c.ast, c.pool, init_declarator.declarator)
				if ok {
					c.globals[pool_string(c.pool, name)] = true
				}
			}
		}
	}
}

// codegen_label is a fresh label for a jump.
codegen_label :: proc(c: ^Codegen, prefix: string) -> string {
	c.labels += 1
	return fmt.tprintf(".L%s%d", prefix, c.labels)
}

// codegen_string_label is the label of a string literal, adding it the first
// time it is seen.
codegen_string_label :: proc(c: ^Codegen, text: string) -> string {
	if label, ok := c.string_labels[text]; ok {
		return label
	}
	label := codegen_label(c, "str")
	c.string_labels[text] = label
	append(&c.string_order, text)
	return label
}

// codegen_float_label is the label of a floating point constant, adding it the
// first time it is seen.
codegen_float_label :: proc(c: ^Codegen, value: f64) -> string {
	bits := transmute(u64)value
	if label, ok := c.float_labels[bits]; ok {
		return label
	}
	label := codegen_label(c, "float")
	c.float_labels[bits] = label
	append(&c.float_order, bits)
	return label
}

// codegen_error reports something the backend cannot compile, so the program is
// not written silently wrong.
codegen_error :: proc(c: ^Codegen, node: NodeId, format: string, args: ..any) {
	span := ast_span(c.ast, node)
	diag_error(c.diags, span, format, ..args)
}
