package integration

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// The programs in programs/ are compiled, linked and run, and the exit code of
// the program is compared with the number in its .exit file. This is the test
// that says the code a program turns into is right, not just the tree it was
// read from.
//
// The programs are freestanding: the compiler writes its own entry point, so
// they are linked with `cc -nostdlib -static` and talk to the kernel directly.

PROGRAMS_DIR :: "test/integration/programs"
PROGRAMS_BUILD_DIR :: ".build/programs"

// compile_program compiles source with one backend and returns its text: the
// assembly `dreamc -S` prints, or, with ir, the module `dreamc --emit-llvm`
// prints.
compile_program :: proc(
	path, source: string,
	target_name := "x86_64-linux",
	ir := false,
) -> (text: string, ok: bool) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, path, source)

	report := strings.builder_make()
	defer strings.builder_destroy(&report)
	diags: dreamc.Diagnostics
	dreamc.diagnostics_init(&diags, &manager)
	defer dreamc.diagnostics_destroy(&diags)
	diags.sink = &report
	diags.panic_on_errors = false

	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	ast: dreamc.Ast
	dreamc.ast_init(&ast)
	defer dreamc.ast_destroy(&ast)

	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, &diags, id, &pool)
	defer dreamc.pp_destroy(&pp)

	parser: dreamc.Parser
	dreamc.parser_init(&parser, &pp, &ast, .C11)
	defer dreamc.parser_destroy(&parser)
	if !dreamc.parser_parse(&parser) {
		return strings.clone(strings.to_string(report)), false
	}

	sema: dreamc.Sema
	checked := dreamc.sema_run(&sema, &ast, &pool, &diags)
	defer dreamc.sema_destroy(&sema)
	if !checked {
		return strings.clone(strings.to_string(report)), false
	}

	target, known := dreamc.target_find(target_name)
	if !known {
		return strings.clone(strings.to_string(report)), false
	}
	out := strings.builder_make()
	defer strings.builder_destroy(&out)
	switch {
	case ir:
		// The intermediate form of a backend, which only LLVM has.
		if target.emit_ir == nil ||
		   !dreamc.codegen_run_ir(&ast, &pool, &diags, &sema, target, &out) {
			return strings.clone(strings.to_string(report)), false
		}
	case target.emit_object != nil:
		// A backend that writes its own object is asked for its text instead, so
		// both backends are exercised.
		if !dreamc.codegen_run_assembly(&ast, &pool, &diags, &sema, target, &out) {
			return strings.clone(strings.to_string(report)), false
		}
	case:
		dreamc.codegen_run(&ast, &pool, &diags, &sema, target, &out)
		if dreamc.diag_has_errors(&diags) {
			return strings.clone(strings.to_string(report)), false
		}
	}
	return strings.clone(strings.to_string(out)), true
}

// run_command runs a program and returns its exit code and whether it ran. A
// program that exits with a nonzero code did run, which is what the tests check.
run_command :: proc(command: []string) -> (code: int, ran: bool) {
	process, start_error := os.process_start({
		command = command,
		stdout = os.stdout,
		stderr = os.stderr,
	})
	if start_error != nil {
		return 0, false
	}
	state, wait_error := os.process_wait(process)
	if wait_error != nil {
		return 0, false
	}
	return state.exit_code, true
}

// run_assembly writes the assembly, assembles and links it, runs the program and
// returns its exit code.
run_assembly :: proc(t: ^testing.T, name, assembly: string) -> int {
	os.make_directory_all(PROGRAMS_BUILD_DIR)
	source := fmt.tprintf("%s/%s.s", PROGRAMS_BUILD_DIR, name)
	executable := fmt.tprintf("%s/%s", PROGRAMS_BUILD_DIR, name)
	if err := os.write_entire_file(source, assembly); err != nil {
		testing.expectf(t, false, "%s: %v", source, err)
		return -1
	}
	link := []string{"cc", "-nostdlib", "-static", "-o", executable, source}
	if code, linked := run_command(link); !linked || code != 0 {
		testing.expectf(t, false, "%s did not assemble and link", name)
		return -1
	}
	code, ran := run_command([]string{executable})
	if !ran {
		return -1
	}
	return code
}

// expected_exit is the number in the .exit file of a program.
expected_exit :: proc(t: ^testing.T, name: string) -> int {
	path := fmt.tprintf("%s/%s.exit", PROGRAMS_DIR, name)
	text, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		testing.expectf(t, false, "%s is missing", path)
		return -1
	}
	defer delete(text)
	value, ok := strconv.parse_int(strings.trim_space(string(text)))
	testing.expectf(t, ok, "%s is not a number", path)
	return value
}

// skip_without_llvm says whether a test has to be skipped, and says so in one
// line when it does: the tests that read an object file need the LLVM backend, and
// a compiler built without it has no such target. A skipped test passes without
// running, which is what the suite does with the tests it cannot reach here.
skip_without_llvm :: proc(name: string) -> bool {
	_, known := dreamc.target_find("llvm")
	if known {
		return false
	}
	fmt.println("skipped:", name, "- this build has no LLVM backend")
	return true
}

// compile_object compiles source to an object file with the LLVM backend, the
// target that writes its own object instead of assembly.
compile_object :: proc(path, source, object: string) -> (report: string, ok: bool) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, path, source)

	builder := strings.builder_make()
	defer strings.builder_destroy(&builder)
	diags: dreamc.Diagnostics
	dreamc.diagnostics_init(&diags, &manager)
	defer dreamc.diagnostics_destroy(&diags)
	diags.sink = &builder
	diags.panic_on_errors = false

	pool: dreamc.Pool
	dreamc.pool_init(&pool)
	defer dreamc.pool_destroy(&pool)

	ast: dreamc.Ast
	dreamc.ast_init(&ast)
	defer dreamc.ast_destroy(&ast)

	pp: dreamc.Preprocessor
	dreamc.pp_init(&pp, &diags, id, &pool)
	defer dreamc.pp_destroy(&pp)

	parser: dreamc.Parser
	dreamc.parser_init(&parser, &pp, &ast, .C11)
	defer dreamc.parser_destroy(&parser)
	if !dreamc.parser_parse(&parser) {
		return strings.clone(strings.to_string(builder)), false
	}

	sema: dreamc.Sema
	if !dreamc.sema_run(&sema, &ast, &pool, &diags) {
		// A run that reports errors leaves what it made for the caller to put away.
		dreamc.sema_destroy(&sema)
		return strings.clone(strings.to_string(builder)), false
	}
	defer dreamc.sema_destroy(&sema)

	target, known := dreamc.target_find("llvm")
	if !known {
		return "this build has no LLVM backend", false
	}
	if !dreamc.codegen_run_object(&ast, &pool, &diags, &sema, target, object) {
		return strings.clone(strings.to_string(builder)), false
	}
	return strings.clone(strings.to_string(builder)), true
}

// run_object links an object file and runs the program it holds.
run_object :: proc(t: ^testing.T, name, object: string) -> int {
	os.make_directory_all(PROGRAMS_BUILD_DIR)
	executable := fmt.tprintf("%s/%s-llvm", PROGRAMS_BUILD_DIR, name)
	link := []string{"cc", "-nostdlib", "-static", "-o", executable, object}
	if code, linked := run_command(link); !linked || code != 0 {
		testing.expectf(t, false, "%s did not link", name)
		return -1
	}
	code, ran := run_command([]string{executable})
	if !ran {
		return -1
	}
	return code
}

@(test)
test_compiled_programs :: proc(t: ^testing.T) {
	entries, err := os.read_directory_by_path(PROGRAMS_DIR, -1, context.allocator)
	testing.expectf(t, err == nil, "%s: %v", PROGRAMS_DIR, err)
	if err != nil {
		return
	}
	defer os.file_info_slice_delete(entries, context.allocator)

	names := make([dynamic]string)
	defer delete(names)
	for entry in entries {
		if strings.has_suffix(entry.name, ".c") {
			append(&names, entry.name[:len(entry.name) - 2])
		}
	}
	slice.sort(names[:])
	testing.expect(t, len(names) > 0, "no programs found, is the test running from the repository root?")

	for name in names {
		source_path := fmt.tprintf("%s/%s.c", PROGRAMS_DIR, name)
		source, read_error := os.read_entire_file(source_path, context.allocator)
		testing.expectf(t, read_error == nil, "%s: %v", source_path, read_error)
		defer delete(source)

		assembly, compiled := compile_program(source_path, string(source))
		if !compiled {
			testing.expectf(t, false, "%s did not compile:\n%s", name, assembly)
			delete(assembly)
			continue
		}
		code := run_assembly(t, name, assembly)
		delete(assembly)
		want := expected_exit(t, name)
		testing.expectf(t, code == want, "%s exited with %d, expected %d", name, code, want)
		if dreamc.DREAMC_LLVM {
			// The same program, through the LLVM backend, which writes an object
			// file of its own rather than assembly.
			object := fmt.tprintf("%s/%s.o", PROGRAMS_BUILD_DIR, name)
			object_report, built := compile_object(source_path, string(source), object)
			if !built {
				testing.expectf(t, false, "%s did not compile with LLVM:\n%s", name, object_report)
				delete(object_report)
				continue
			}
			delete(object_report)
			object_code := run_object(t, name, object)
			testing.expectf(t, object_code == want, "%s exited with %d through LLVM, expected %d", name, object_code, want)
		}
	}
}

@(test)
test_float_constant_too_large_is_infinity :: proc(t: ^testing.T) {
	// A decimal constant too large for a double is the infinity it rounds to, which is
	// what gcc makes of it: it warns and carries on. <math.h> writes INFINITY as
	// 1e5000f when the compiler has no builtin to ask for one, so this has to build.
	if skip_without_llvm("test_float_constant_too_large_is_infinity") {
		return
	}
	report, ok := compile_object("big.c", "int main(void) { return 1e400 > 0 ? 0 : 1; }\n", ".build/programs/big.o")
	defer delete(report)
	testing.expect(t, ok, report)
	testing.expect(t, strings.contains(report, "exceeds the range"), report)
}

@(test)
test_float_constant_too_large_in_every_place_it_may_stand :: proc(t: ^testing.T) {
	// The same constant where an initial value, a return, a negative value and a
	// _Bool conversion put it: each builds, each says the constant exceeds the range,
	// and none of them crashes the compiler.
	if skip_without_llvm("test_float_constant_too_large_in_every_place_it_may_stand") {
		return
	}
	sources := []string{
		"double g = 1e400;\nint main(void) { return 0; }\n",
		"float g = 1e400;\nint main(void) { return 0; }\n",
		"int main(void) { static double d = 1e400; return 0; }\n",
		"double a[2] = {1e400};\nint main(void) { return 0; }\n",
		"float f(void) { return 1e400; }\nint main(void) { return 0; }\n",
		"int main(void) { double d = -1e400; return d > 0; }\n",
		"int main(void) { _Bool b = 1e400; return b; }\n",
	}
	for source in sources {
		report, ok := compile_object("big.c", source, ".build/programs/big.o")
		testing.expectf(t, ok, "%s\n%s", source, report)
		testing.expectf(t, strings.contains(report, "exceeds the range"), "%s\n%s", source, report)
		delete(report)
	}
}

@(test)
test_float_constant_out_of_range_in_hex_is_infinity :: proc(t: ^testing.T) {
	// A hexadecimal constant too large for a double is infinity, which is what gcc
	// makes of it too: it is not an error (6.4.4.2p4 leaves the value undefined
	// rather than making it a constraint).
	if skip_without_llvm("test_float_constant_out_of_range_in_hex_is_infinity") {
		return
	}
	report, ok := compile_object("hex.c", "double d = 0x1p9999;\nint main(void) { return d > 0; }\n", ".build/programs/hex.o")
	defer delete(report)
	testing.expectf(t, ok, "unexpected diagnostics:\n%s", report)
}

// LITERALS_PROGRAM uses several string literals and floating point constants, so
// the data section of its assembly has an order to get right.
LITERALS_PROGRAM :: `
int printf(const char *, ...);

double half(double x) {
	return x * 0.5;
}

int main(void) {
	printf("alpha\n");
	printf("beta\n");
	printf("gamma\n");
	printf("%f %f\n", half(4.0), 2.25);
	return 0;
}
`

// rodata_labels is the labels the data section of an assembly file lists, in the
// order it lists them.
rodata_labels :: proc(assembly: string) -> (labels: [dynamic]string) {
	start := strings.index(assembly, ".section .rodata")
	if start < 0 {
		return
	}
	section := assembly[start:]
	for i := 0; i < len(section); i += 1 {
		if section[i] != '.' || i + 1 >= len(section) || section[i + 1] != 'L' {
			continue
		}
		end := i
		for end < len(section) && section[end] != ':' {
			end += 1
		}
		append(&labels, section[i:end])
		i = end
	}
	return
}

// label_number is the number in a label: 3 for .Lstr3.
label_number :: proc(label: string) -> (number: int) {
	for i := len(label) - 1; i >= 0 && label[i] >= '0' && label[i] <= '9'; i -= 1 {
		number = number * 10 + int(label[i] - '0')
	}
	return
}

// The data section lists the literals in the order the program first used them,
// which is the order their labels were numbered in. The order once came from a map
// read in no order at all, so the same file gave different bytes every run.
@(test)
test_data_section_is_in_order :: proc(t: ^testing.T) {
	assembly, ok := compile_program("strings.c", LITERALS_PROGRAM)
	defer delete(assembly)
	testing.expect(t, ok)
	labels := rodata_labels(assembly)
	defer delete(labels)
	testing.expect(t, len(labels) > 1)
	// The constants come first and then the strings, each in the order the program
	// first used them, which is the order their labels were numbered in.
	seen_string := false
	previous := 0
	for label in labels {
		is_string := strings.has_prefix(label, ".Lstr")
		if is_string && !seen_string {
			seen_string = true
			previous = 0
		}
		testing.expectf(t, is_string == seen_string, "the data section mixes constants and strings")
		number := label_number(label)
		testing.expectf(t, number > previous, "the data section lists %s out of order", label)
		previous = number
	}
	// And the same file gives the same bytes again.
	again, again_ok := compile_program("strings.c", LITERALS_PROGRAM)
	defer delete(again)
	testing.expect(t, again_ok)
	testing.expectf(t, again == assembly, "the same file gave two different assemblies")
}
