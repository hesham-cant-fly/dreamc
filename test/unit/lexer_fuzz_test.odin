package unit

import "core:math/rand"
import "core:testing"
import dreamc "dreamc:."

// Fuzz tests for the lexer. They use a fixed seed, so a failure can be
// repeated; the failing source is printed with %q.

// check_lexes_cleanly lexes source and checks what must hold for any input:
// lexing ends, the tokens are in order inside the source and do not overlap,
// and it ends with Eof.
check_lexes_cleanly :: proc(t: ^testing.T, source: string) -> bool {
	lexer: dreamc.Lexer
	lexer_for(&lexer, source)
	previous_end := 0
	// Every token, error and skipped byte moves the lexer forward, so there
	// can not be more tokens than bytes.
	for count := 0; ; count += 1 {
		if count > len(source) + 1 {
			testing.expectf(t, false, "lexer did not end: %q", source)
			return false
		}
		token := dreamc.lexer_next(&lexer)
		if token.kind == .Eof {
			testing.expectf(t, token.span.start == len(source) && token.span.end == len(source), "Eof is not at the end: %q", source)
			return true
		}
		ok := token.span.start >= previous_end && token.span.end > token.span.start && token.span.end <= len(source)
		if !ok {
			testing.expectf(t, false, "bad span %v after %d in %q", token.span, previous_end, source)
			return false
		}
		previous_end = token.span.end
	}
	return true
}

@(test)
test_fuzz_random_bytes :: proc(t: ^testing.T) {
	state := rand.create(1)
	generator := rand.default_random_generator(&state)
	for round in 0 ..< 3000 {
		length := rand.int_max(80, generator)
		bytes := make([]u8, length, context.temp_allocator)
		for &b in bytes {
			b = u8(rand.uint32(generator))
		}
		if !check_lexes_cleanly(t, string(bytes)) {
			return
		}
		free_all(context.temp_allocator)
	}
}

// Bytes that mean something to the lexer come up far more often in C-like text
// than in uniform random bytes, so mix pieces of C and break them up.
@(test)
test_fuzz_pieces_of_c :: proc(t: ^testing.T) {
	pieces := [?]string {
		"int", "x", "_a1", "$", "caf\u00e9", "\\u00e9", "\\U0001F600", "\\u12", "\xff", "\xc3",
		"0", "08", "0x", "0x1p", "1e", "1e+", "1.5f", ".5", "1.2.3", "42ull", "12abc",
		"\"", "'", "\"abc\"", "'a'", "'ab'", "''", "L\"", "u8'", "U'", "\\x", "\\q", "\\0", "\\\n", "\\\r\n", "\\",
		"/*", "*/", "//", "/", "*", "\n", "\r\n", "\r", " ", "\t", "\v", "\f",
		"+", "++", "+++", "-", "->", "<<=", "<:", "%:%:", "...", "..", ".", "#", "##", "@", "`", "\x00",
	}
	state := rand.create(2)
	generator := rand.default_random_generator(&state)
	for round in 0 ..< 3000 {
		builder := make([dynamic]u8, context.temp_allocator)
		for _ in 0 ..< rand.int_max(24, generator) {
			append(&builder, ..transmute([]u8)pieces[rand.int_max(len(pieces), generator)])
		}
		if !check_lexes_cleanly(t, string(builder[:])) {
			return
		}
		free_all(context.temp_allocator)
	}
}

// Every prefix of a valid file is cut in the middle of some token or
// comment. None of them may crash.
@(test)
test_fuzz_every_prefix :: proc(t: ^testing.T) {
	source := "int main(void) { char *s = L\"a\\x41\\u00e9\"; /* c */ return 0x1p3 + 'a' + caf\\u00e9; } // end\n"
	for end in 0 ..= len(source) {
		if !check_lexes_cleanly(t, source[:end]) {
			return
		}
		free_all(context.temp_allocator)
	}
}
