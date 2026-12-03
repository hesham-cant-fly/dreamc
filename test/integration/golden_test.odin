package integration

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import dreamc "dreamc:."

// Golden tests for the lexer. Every cases/NAME.c is lexed and the result is
// compared with cases/NAME.golden: the tokens as --tokens prints them, then,
// when there were any, the diagnostics under a "# diagnostics" line.
//
// After an intended change, regenerate the files, read the diff, and commit it:
//
//   odin test test/integration -collection:dreamc=source -define:UPDATE_GOLDEN=true
//
// The tests run from the root of the repository.

UPDATE_GOLDEN :: #config(UPDATE_GOLDEN, false)

CASES_DIR :: "test/integration/cases"

// lex_to_text lexes source the way `dreamc --tokens` does.
lex_to_text :: proc(path: string, source: string) -> string {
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

	lexer: dreamc.Lexer
	dreamc.lexer_init(&lexer, &diags, id, &pool)
	out := strings.builder_make()
	dreamc.dump_tokens(&out, &lexer)
	if len(report.buf) > 0 {
		strings.write_string(&out, "# diagnostics\n")
		strings.write_string(&out, strings.to_string(report))
	}
	return strings.to_string(out)
}

@(test)
test_golden_lexer_cases :: proc(t: ^testing.T) {
	entries, dir_error := os.read_directory_by_path(CASES_DIR, -1, context.allocator)
	testing.expect_value(t, dir_error, nil)
	defer os.file_info_slice_delete(entries, context.allocator)

	names := make([dynamic]string)
	defer delete(names)
	for entry in entries {
		if strings.has_suffix(entry.name, ".c") {
			append(&names, entry.name[:len(entry.name) - 2])
		}
	}
	slice.sort(names[:])
	testing.expect(t, len(names) > 0, "no cases found, is the test running from the repository root?")

	for name in names {
		source_path := fmt.tprintf("%s/%s.c", CASES_DIR, name)
		golden_path := fmt.tprintf("%s/%s.golden", CASES_DIR, name)
		source, source_error := os.read_entire_file(source_path, context.allocator)
		testing.expectf(t, source_error == nil, "%s: %v", source_path, source_error)
		defer delete(source)

		got := lex_to_text(source_path, string(source))
		defer delete(got)

		when UPDATE_GOLDEN {
			write_error := os.write_entire_file(golden_path, got)
			testing.expectf(t, write_error == nil, "%s: %v", golden_path, write_error)
		} else {
			want, want_error := os.read_entire_file(golden_path, context.allocator)
			if want_error != nil {
				testing.expectf(t, false, "%s is missing, generate it with -define:UPDATE_GOLDEN=true", golden_path)
				continue
			}
			defer delete(want)
			if got != string(want) {
				testing.expectf(t, false, "%s does not match\n--- want\n%s--- got\n%s", golden_path, want, got)
			}
		}
	}
}
