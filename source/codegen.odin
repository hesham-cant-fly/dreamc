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

// A backend.
Target :: struct {
	name: string,
	// emit writes the program for the translation unit of the codegen.
	emit: proc(c: ^Codegen),
}

// The backends the compiler has.
TARGETS :: [?]Target{
	{name = "x86_64-linux", emit = x86_64_emit},
}

DEFAULT_TARGET :: "x86_64-linux"

// target_find looks a backend up by the name --target takes.
target_find :: proc(name: string) -> (Target, bool) {
	for target in TARGETS {
		if target.name == name {
			return target, true
		}
	}
	return {}, false
}

// target_names is the list of the backends, for the usage message.
target_names :: proc() -> string {
	b := strings.builder_make(context.temp_allocator)
	for target, i in TARGETS {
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
	// The functions and global variables of the file, by name, with the label
	// they are known by.
	functions: map[string]bool,
	globals:   map[string]bool,
}

// codegen_run writes the program of a checked file with one backend.
codegen_run :: proc(
	ast: ^Ast,
	pool: ^Pool,
	diags: ^Diagnostics,
	sema: ^Sema,
	target: Target,
	out: ^strings.Builder,
) {
	c := Codegen{
		ast           = ast,
		pool          = pool,
		diags         = diags,
		sema          = sema,
		target        = target,
		out           = out,
		string_labels = make(map[string]string),
		float_labels  = make(map[u64]string),
		functions     = make(map[string]bool),
		globals       = make(map[string]bool),
	}
	defer delete(c.string_labels)
	defer delete(c.float_labels)
	defer delete(c.functions)
	defer delete(c.globals)
	codegen_collect_symbols(&c)
	target.emit(&c)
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
	return label
}

// codegen_error reports something the backend cannot compile, so the program is
// not written silently wrong.
codegen_error :: proc(c: ^Codegen, node: NodeId, format: string, args: ..any) {
	span := ast_span(c.ast, node)
	diag_error(c.diags, span, format, ..args)
}
