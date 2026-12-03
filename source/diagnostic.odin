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
	// The #include directives that led to span's file, outermost first. Empty
	// for the main file. Owned by the Diagnostics that holds it.
	includes: []Span,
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
	// While above zero, reports are dropped. The lexer uses it to scan text that
	// the preprocessor skips (an #if 0 group) without complaints.
	suppress:        int,
	// The #include directives being read right now, outermost first. The
	// preprocessor pushes and pops them; every report copies the list.
	includes:        [dynamic]Span,
}

diagnostics_init :: proc(diags: ^Diagnostics, manager: ^SourceManager, allocator := context.allocator) {
	diags^ = {}
	diags.manager = manager
	diags.panic_on_errors = true
	diags.color = terminal.is_terminal(os.stderr) && terminal.color_enabled
	diags.allocator = allocator
	diags.items = make([dynamic]Diagnostic, allocator)
	diags.includes = make([dynamic]Span, allocator)
}

diagnostics_destroy :: proc(diags: ^Diagnostics) {
	for item in diags.items {
		delete(item.message, diags.allocator)
		delete(item.includes, diags.allocator)
	}
	delete(diags.items)
	delete(diags.includes)
	diags^ = {}
}

diag_error :: proc(diags: ^Diagnostics, span: Span, format: string, args: ..any) {
	diag_report(diags, .Error, span, format, ..args)
}

diag_warning :: proc(diags: ^Diagnostics, span: Span, format: string, args: ..any) {
	diag_report(diags, .Warning, span, format, ..args)
}

diag_report :: proc(diags: ^Diagnostics, severity: Severity, span: Span, format: string, args: ..any) {
	if diags.suppress > 0 {
		return
	}
	message := fmt.aprintf(format, ..args, allocator = diags.allocator)
	diagnostic := Diagnostic{severity = severity, span = span, message = message}
	if len(diags.includes) > 0 {
		diagnostic.includes = make([]Span, len(diags.includes), diags.allocator)
		copy(diagnostic.includes, diags.includes[:])
	}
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
// of the span's start is shown with carets under the span. When the span goes
// over several lines, the rest of the first line is marked and the last line is
// shown too, marked up to the span's end, with "..." between them when lines
// are left out. With color
// on, the selected characters and the carets are printed in the severity's
// color (ANSI escape codes).
diag_format :: proc(manager: ^SourceManager, diagnostic: Diagnostic, color := false, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	label := diagnostic.severity == .Error ? "Error" : "Warning"
	hue := diagnostic.severity == .Error ? ANSI_RED : ANSI_YELLOW
	bold := color ? ANSI_BOLD : ""
	paint := color ? hue : ""
	reset := color ? ANSI_RESET : ""

	for include in diagnostic.includes {
		if manager != nil && span_valid(manager, include) {
			fmt.sbprintf(&b, "%sIn file included from %s:%d:%s\n", bold, source_path(manager, include.source), span_start_line(manager, include), reset)
		}
	}

	span := diagnostic.span
	if manager == nil || !span_valid(manager, span) {
		fmt.sbprintf(&b, "%s%s%s: %s\n\n", paint, label, reset, diagnostic.message)
		return strings.to_string(b)
	}

	line_number := span_start_line(manager, span)
	column := span_start_column(manager, span)
	end_line := span_end_line(manager, span)
	end_column := span_end_column(manager, span)
	// A span that ends right after a line break (an unterminated comment at
	// the end of the file) ends on the line before.
	if end_column == 1 && end_line > line_number {
		end_line -= 1
		end_column = len(source_line_text(manager, span.source, end_line)) + 1
	}
	path := source_path(manager, span.source)
	fmt.sbprintf(&b, "%s%s:%d:%d:%s %s%s%s: %s\n", bold, path, line_number, column, reset, paint, label, reset, diagnostic.message)

	// The gutter is as wide as the biggest line number shown.
	width := len(fmt.tprintf("%d", end_line))
	gutter := strings.repeat(" ", width, context.temp_allocator)
	fmt.sbprintf(&b, "%s |\n", gutter)

	first := source_line_text(manager, span.source, line_number)
	start_index := min(column - 1, len(first))
	if end_line == line_number {
		end_index := min(end_column - 1, len(first))
		diag_write_line(&b, line_number, width, first, start_index, end_index, paint, reset)
	} else {
		diag_write_line(&b, line_number, width, first, start_index, len(first), paint, reset)
		if end_line > line_number + 1 {
			fmt.sbprintf(&b, "%s | ...\n", gutter)
		}
		last := source_line_text(manager, span.source, end_line)
		// The marked part starts at the first non-blank character.
		last_start := 0
		for last_start < len(last) && (last[last_start] == ' ' || last[last_start] == '\t') {
			last_start += 1
		}
		last_end := min(end_column - 1, len(last))
		last_start = min(last_start, last_end)
		diag_write_line(&b, end_line, width, last, last_start, last_end, paint, reset)
	}
	strings.write_byte(&b, '\n')
	return strings.to_string(b)
}

// diag_write_line writes a numbered source line and, under it, carets for
// line[start:end]. Columns are byte columns; carets are counted in characters,
// and tabs before the span are copied so the carets line up under any tab width.
@(private = "file")
diag_write_line :: proc(b: ^strings.Builder, number: int, width: int, line: string, start, end: int, paint, reset: string) {
	fmt.sbprintf(b, "%*d | %s%s%s%s%s\n", width, number, line[:start], paint, line[start:end], reset, line[end:])
	fmt.sbprintf(b, "%s | ", strings.repeat(" ", width, context.temp_allocator))
	for c in line[:start] {
		strings.write_byte(b, c == '\t' ? '\t' : ' ')
	}
	carets := max(utf8.rune_count_in_string(line[start:end]), 1)
	strings.write_string(b, paint)
	for _ in 0 ..< carets {
		strings.write_byte(b, '^')
	}
	strings.write_string(b, reset)
	strings.write_byte(b, '\n')
}

ANSI_RESET :: "\x1b[0m"
ANSI_BOLD :: "\x1b[1m"
ANSI_RED :: "\x1b[1;31m"
ANSI_YELLOW :: "\x1b[1;33m"
