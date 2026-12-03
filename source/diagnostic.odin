package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:terminal"
import "core:strings"
import "core:unicode/utf8"

// Error reporting for the whole compiler. Any stage (lexer, parser, semantic
// analysis) reports problems with diag_error or diag_warning, giving a Span and
// a message. Each report is printed right away in a readable form and also
// kept in Diagnostics.items, so a stage can go on after an error and find more.
// Once a stage has finished, diag_abort_if_errors stops the compiler when
// any error was reported.
//
//   error: unterminated string literal
//     --> main.c:3:9
//      |
//    3 |     x = "abc
//      |         ^^^^
//
// Messages are formatted with core:fmt (diag_error(d, span, "bad %s", name)).

Severity :: enum {
	Warning,
	Error,
}

Diagnostic :: struct {
	severity: Severity,
	span:     Span,
	message:  string, // owned by the Diagnostics that holds it
}

Diagnostics :: struct {
	manager:         ^SourceManager,
	items:           [dynamic]Diagnostic,
	error_count:     int,
	warning_count:   int,
	// Where reports are printed. nil means stderr.
	sink:            ^strings.Builder,
	// Whether diag_abort_if_errors panics. Tests turn this off.
	panic_on_errors: bool,
	// Whether reports use ANSI colors. Set by diagnostics_init to whether stderr
	// is a terminal that takes colors. Only used for stderr, never for a sink.
	color:           bool,
	allocator:       mem.Allocator,
}

diagnostics_init :: proc(diags: ^Diagnostics, manager: ^SourceManager, allocator := context.allocator) {
	diags^ = {}
	diags.manager = manager
	diags.panic_on_errors = true
	diags.color = terminal.is_terminal(os.stderr) && terminal.color_enabled
	diags.allocator = allocator
	diags.items = make([dynamic]Diagnostic, allocator)
}

diagnostics_destroy :: proc(diags: ^Diagnostics) {
	for item in diags.items {
		delete(item.message, diags.allocator)
	}
	delete(diags.items)
	diags^ = {}
}

diag_error :: proc(diags: ^Diagnostics, span: Span, format: string, args: ..any) {
	diag_report(diags, .Error, span, format, ..args)
}

diag_warning :: proc(diags: ^Diagnostics, span: Span, format: string, args: ..any) {
	diag_report(diags, .Warning, span, format, ..args)
}

diag_report :: proc(diags: ^Diagnostics, severity: Severity, span: Span, format: string, args: ..any) {
	message := fmt.aprintf(format, ..args, allocator = diags.allocator)
	diagnostic := Diagnostic{severity = severity, span = span, message = message}
	append(&diags.items, diagnostic)
	switch severity {
	case .Error:
		diags.error_count += 1
	case .Warning:
		diags.warning_count += 1
	}
	text := diag_format(diags.manager, diagnostic, diags.sink == nil && diags.color, context.temp_allocator)
	diag_print(diags, text)
}

diag_has_errors :: proc(diags: ^Diagnostics) -> bool {
	return diags.error_count > 0
}

// diag_abort_if_errors prints a summary and panics when an error was reported
// (unless panic_on_errors is off). Call it when a stage is done.
diag_abort_if_errors :: proc(diags: ^Diagnostics) {
	if diags.error_count == 0 {
		return
	}
	summary := fmt.tprintf("Error: aborting due to %d error%s\n", diags.error_count, diags.error_count == 1 ? "" : "s")
	diag_print(diags, summary)
	if diags.panic_on_errors {
		panic("compilation failed")
	}
}

@(private = "file")
diag_print :: proc(diags: ^Diagnostics, text: string) {
	if diags.sink != nil {
		strings.write_string(diags.sink, text)
	} else {
		fmt.eprint(text)
	}
}

// diag_format renders one diagnostic, ending in a blank line. The source line
// of the span's start is shown with carets under the span; when the span goes
// on over several lines the carets run to the end of the first one. With color
// on, the selected characters and the carets are printed in the severity's
// color (ANSI escape codes).
diag_format :: proc(manager: ^SourceManager, diagnostic: Diagnostic, color := false, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	label := diagnostic.severity == .Error ? "Error" : "Warning"
	hue := diagnostic.severity == .Error ? ANSI_RED : ANSI_YELLOW
	bold := color ? ANSI_BOLD : ""
	paint := color ? hue : ""
	reset := color ? ANSI_RESET : ""

	span := diagnostic.span
	if manager == nil || !span_valid(manager, span) {
		fmt.sbprintf(&b, "%s%s%s: %s\n\n", paint, label, reset, diagnostic.message)
		return strings.to_string(b)
	}

	line_number := span_start_line(manager, span)
	column := span_start_column(manager, span)
	end_line := span_end_line(manager, span)
	line := source_line_text(manager, span.source, line_number)

	path := source_path(manager, span.source)
	fmt.sbprintf(&b, "%s%s:%d:%d:%s %s%s%s: %s\n", bold, path, line_number, column, reset, paint, label, reset, diagnostic.message)

	number := fmt.tprintf("%d", line_number)
	gutter := strings.repeat(" ", len(number), context.temp_allocator)
	fmt.sbprintf(&b, "%s |\n", gutter)

	// Columns are byte columns. Carets are counted in characters, and tabs
	// before the span are copied so the carets line up under any tab width.
	start_index := min(column - 1, len(line))
	end_index := len(line)
	if end_line == line_number {
		end_index = min(span_end_column(manager, span) - 1, len(line))
	}
	fmt.sbprintf(&b, "%s | %s%s%s%s%s\n", number, line[:start_index], paint, line[start_index:end_index], reset, line[end_index:])

	fmt.sbprintf(&b, "%s | ", gutter)
	for c in line[:start_index] {
		strings.write_byte(&b, c == '\t' ? '\t' : ' ')
	}
	carets := max(utf8.rune_count_in_string(line[start_index:end_index]), 1)
	strings.write_string(&b, paint)
	for _ in 0 ..< carets {
		strings.write_byte(&b, '^')
	}
	strings.write_string(&b, reset)
	strings.write_byte(&b, '\n')
	if end_line != line_number {
		fmt.sbprintf(&b, "%s = the span continues to line %d\n", gutter, end_line)
	}
	strings.write_byte(&b, '\n')
	return strings.to_string(b)
}

ANSI_RESET :: "\x1b[0m"
ANSI_BOLD :: "\x1b[1m"
ANSI_RED :: "\x1b[1;31m"
ANSI_YELLOW :: "\x1b[1;33m"
