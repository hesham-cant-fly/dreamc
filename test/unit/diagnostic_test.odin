package unit

import "core:strings"
import "core:testing"
import dreamc "dreamc:."

@(test)
test_diag_format_single_line :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "main.c", "int x;\n\tx = \"abc\n")

	diagnostic := dreamc.Diagnostic{severity = .Error, span = {source = id, start = 12, end = 16}, message = "unterminated string literal"}
	text := dreamc.diag_format(&manager, diagnostic)
	defer delete(text)
	want := "main.c:2:6: Error: unterminated string literal\n" +
	        "  |\n" +
	        "2 | \tx = \"abc\n" +
	        "  | \t    ^^^^\n\n"
	testing.expect_value(t, text, want)
}

@(test)
test_diag_format_multi_line_and_no_source :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "a.c", "a /* open\nmore\n")

	diagnostic := dreamc.Diagnostic{severity = .Warning, span = {source = id, start = 2, end = 14}, message = "odd"}
	text := dreamc.diag_format(&manager, diagnostic)
	defer delete(text)
	want := "a.c:1:3: Warning: odd\n" +
	        "  |\n" +
	        "1 | a /* open\n" +
	        "  |   ^^^^^^^\n" +
	        "2 | more\n" +
	        "  | ^^^^\n\n"
	testing.expect_value(t, text, want)

	gap_id := dreamc.source_add(&manager, "b.c", "x /*\n\n\n\t  end */ y\n")
	gap := dreamc.Diagnostic{severity = .Error, span = {source = gap_id, start = 2, end = 16}, message = "gap"}
	gap_text := dreamc.diag_format(&manager, gap)
	defer delete(gap_text)
	gap_want := "b.c:1:3: Error: gap\n" +
	            "  |\n" +
	            "1 | x /*\n" +
	            "  |   ^^\n" +
	            "  | ...\n" +
	            "4 | \t  end */ y\n" +
	            "  | \t  ^^^^^^\n\n"
	testing.expect_value(t, gap_text, gap_want)

	bare := dreamc.Diagnostic{severity = .Error, span = {source = dreamc.NO_SOURCE}, message = "no file"}
	bare_text := dreamc.diag_format(&manager, bare)
	defer delete(bare_text)
	testing.expect_value(t, bare_text, "Error: no file\n\n")
}

@(test)
test_diagnostics_collect_count_and_print :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "a.c", "x y")

	out: strings.Builder
	strings.builder_init(&out)
	defer strings.builder_destroy(&out)
	diags: dreamc.Diagnostics
	dreamc.diagnostics_init(&diags, &manager)
	defer dreamc.diagnostics_destroy(&diags)
	diags.sink = &out
	diags.panic_on_errors = false

	dreamc.diag_error(&diags, {source = id, start = 0, end = 1}, "bad %s %d", "thing", 7)
	dreamc.diag_warning(&diags, {source = id, start = 2, end = 3}, "meh")
	dreamc.diag_abort_if_errors(&diags)

	testing.expect_value(t, diags.error_count, 1)
	testing.expect_value(t, diags.warning_count, 1)
	testing.expect_value(t, len(diags.items), 2)
	testing.expect_value(t, diags.items[0].message, "bad thing 7")
	text := strings.to_string(out)
	testing.expect(t, strings.contains(text, "a.c:1:1: Error: bad thing 7\n"))
	testing.expect(t, strings.contains(text, "Warning: meh"))
	testing.expect(t, strings.has_suffix(text, "Error: aborting due to 1 error\n"))
}

@(test)
test_diag_format_color :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "a.c", "x @ y")

	diagnostic := dreamc.Diagnostic{severity = .Error, span = {source = id, start = 2, end = 3}, message = "bad"}
	text := dreamc.diag_format(&manager, diagnostic, color = true)
	defer delete(text)
	testing.expect(t, strings.contains(text, "1 | x \x1b[1;31m@\x1b[0m y\n"))
	testing.expect(t, strings.contains(text, "  |   \x1b[1;31m^\x1b[0m\n"))
	testing.expect(t, strings.contains(text, "\x1b[1;31mError\x1b[0m: bad"))
}
