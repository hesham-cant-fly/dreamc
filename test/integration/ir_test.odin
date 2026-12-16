package integration

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// The intermediate form is what --emit-llvm prints: the module LLVM holds, as
// text, which is what llvm-as reads. The test reads that text back here and checks
// it says what the program says.

IR_PROGRAM :: `
int add(int a, int b) {
	return a + b;
}

int main(void) {
	return add(2, 3);
}
`

@(test)
test_ir_text_is_the_module :: proc(t: ^testing.T) {
	if _, known := dreamc.target_find("llvm"); !known {
		// A build without LLVM has no intermediate form, so there is no text to
		// read and nothing to check here.
		return
	}
	ir, ok := compile_program("ir.c", IR_PROGRAM, "llvm", true)
	defer delete(ir)
	testing.expect(t, ok)
	testing.expect(t, strings.has_prefix(ir, "; ModuleID = 'dreamc'"))
	testing.expect(t, strings.contains(ir, `target triple = "x86_64-unknown-linux-gnu"`))
	testing.expect(t, strings.contains(ir, "define i32 @add("))
	testing.expect(t, strings.contains(ir, "define i32 @main("))
}

// A backend with no intermediate form has nothing to print, which --emit-llvm
// reports as an error instead of printing nothing.
@(test)
test_backend_without_ir :: proc(t: ^testing.T) {
	target, known := dreamc.target_find("x86_64-linux")
	testing.expect(t, known)
	testing.expect(t, target.emit_ir == nil)
}
