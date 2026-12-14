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
	// Where a macro was used, when the report is about a token that came out of
	// expanding it: the note under the report points there. Invalid when there is
	// no macro behind the token.
	expansion: Span,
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
	diagnostic := diag_make(diags, severity, span, format, ..args)
	diag_emit(diags, diagnostic)
}

// diag_report_expansion is diag_report for a token that came out of a macro: the
// note points at the place the macro was used, which is where the reader has to
// look to see what is wrong.
diag_report_expansion :: proc(diags: ^Diagnostics, severity: Severity, span, expansion: Span, format: string, args: ..any) {
	diagnostic := diag_make(diags, severity, span, format, ..args)
	diagnostic.expansion = expansion
	diag_emit(diags, diagnostic)
}

// diag_make builds a diagnostic, or an empty one when reports are suppressed.
@(private = "file")
diag_make :: proc(diags: ^Diagnostics, severity: Severity, span: Span, format: string, args: ..any) -> Diagnostic {
	if diags.suppress > 0 {
		return {}
	}
	message := fmt.aprintf(format, ..args, allocator = diags.allocator)
	diagnostic := Diagnostic{severity = severity, span = span, message = message}
	if len(diags.includes) > 0 {
		diagnostic.includes = make([]Span, len(diags.includes), diags.allocator)
		copy(diagnostic.includes, diags.includes[:])
	}
	return diagnostic
}

// diag_emit keeps a diagnostic and prints it. An empty one, from a suppressed
// report, is dropped.
@(private = "file")
diag_emit :: proc(diags: ^Diagnostics, diagnostic: Diagnostic) {
	if diagnostic.message == "" {
		return
	}
	append(&diags.items, diagnostic)
	switch diagnostic.severity {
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
	style := diag_style(diagnostic.severity, color)
	diag_write_includes(&b, manager, diagnostic, style)
	span := diagnostic.span
	if manager == nil || !span_valid(manager, span) {
		fmt.sbprintf(&b, "%s%s%s: %s\n\n", style.paint, style.label, style.reset, diagnostic.message)
		return strings.to_string(b)
	}
	diag_write_location(&b, manager, span, diagnostic.message, style)
	diag_write_span(&b, manager, span, style)
	diag_write_expansion(&b, manager, diagnostic.expansion, style)
	strings.write_byte(&b, '\n')
	return strings.to_string(b)
}

// DiagStyle holds the colors and the word a diagnostic prints for its severity.
@(private = "file")
DiagStyle :: struct {
	label: string,
	bold:  string,
	paint: string,
	reset: string,
}

@(private = "file")
diag_style :: proc(severity: Severity, color: bool) -> DiagStyle {
	hue := severity == .Error ? ANSI_RED : ANSI_YELLOW
	return DiagStyle {
		label = severity == .Error ? "Error" : "Warning",
		bold = color ? ANSI_BOLD : "",
		paint = color ? hue : "",
		reset = color ? ANSI_RESET : "",
	}
}

// diag_write_expansion writes the note that says a token came out of a macro, and
// shows the place the macro was used.
@(private = "file")
diag_write_expansion :: proc(b: ^strings.Builder, manager: ^SourceManager, expansion: Span, style: DiagStyle) {
	if manager == nil || expansion == (Span{}) || !span_valid(manager, expansion) {
		return
	}
	fmt.sbprintf(b, "%snote:%s in expansion of the macro used here\n", style.bold, style.reset)
	diag_write_span(b, manager, expansion, style)
}

// diag_write_includes writes the chain of files the span was included from.
@(private = "file")
diag_write_includes :: proc(b: ^strings.Builder, manager: ^SourceManager, diagnostic: Diagnostic, style: DiagStyle) {
	for include in diagnostic.includes {
		if manager != nil && span_valid(manager, include) {
			fmt.sbprintf(b, "%sIn file included from %s:%d:%s\n", style.bold, source_path(manager, include.source), span_start_line(manager, include), style.reset)
		}
	}
}

// diag_write_location writes the "file:line:column" line of a diagnostic.
@(private = "file")
diag_write_location :: proc(b: ^strings.Builder, manager: ^SourceManager, span: Span, message: string, style: DiagStyle) {
	line_number := span_start_line(manager, span)
	column := span_start_column(manager, span)
	fmt.sbprintf(b, "%s%s:%d:%d:%s %s%s%s: %s\n", style.bold, source_path(manager, span.source), line_number, column, style.reset, style.paint, style.label, style.reset, message)
}

// diag_write_span writes the source lines the span covers, with carets under the
// selected characters.
@(private = "file")
diag_write_span :: proc(b: ^strings.Builder, manager: ^SourceManager, span: Span, style: DiagStyle) {
	line_number := span_start_line(manager, span)
	end_line, end_column := diag_span_end(manager, span, line_number)
	gutter, width := diag_write_gutter(b, end_line)
	first := source_line_text(manager, span.source, line_number)
	start_index := min(span_start_column(manager, span) - 1, len(first))
	if end_line == line_number {
		diag_write_line(b, line_number, width, first, start_index, min(end_column - 1, len(first)), style.paint, style.reset)
		return
	}
	diag_write_line(b, line_number, width, first, start_index, len(first), style.paint, style.reset)
	if end_line > line_number + 1 {
		fmt.sbprintf(b, "%s | ...\n", gutter)
	}
	diag_write_last_line(b, manager, span.source, end_line, end_column, width, style)
}

// diag_span_end finds the last line and column a span covers. A span that ends
// right after a line break (an unterminated comment at the end of the file) ends
// on the line before.
@(private = "file")
diag_span_end :: proc(manager: ^SourceManager, span: Span, line_number: int) -> (end_line, end_column: int) {
	end_line = span_end_line(manager, span)
	end_column = span_end_column(manager, span)
	if end_column == 1 && end_line > line_number {
		end_line -= 1
		end_column = len(source_line_text(manager, span.source, end_line)) + 1
	}
	return
}

// diag_write_gutter writes the blank line above the source line, as wide as the
// biggest line number shown, and returns it and its width.
@(private = "file")
diag_write_gutter :: proc(b: ^strings.Builder, end_line: int) -> (gutter: string, width: int) {
	width = len(fmt.tprintf("%d", end_line))
	gutter = strings.repeat(" ", width, context.temp_allocator)
	fmt.sbprintf(b, "%s |\n", gutter)
	return
}

// diag_write_last_line writes the line a multi-line span ends on. The marked
// part starts at the first non-blank character.
@(private = "file")
diag_write_last_line :: proc(b: ^strings.Builder, manager: ^SourceManager, source: SourceId, line_number, end_column, width: int, style: DiagStyle) {
	last := source_line_text(manager, source, line_number)
	start := 0
	for start < len(last) && (last[start] == ' ' || last[start] == '\t') {
		start += 1
	}
	end := min(end_column - 1, len(last))
	diag_write_line(b, line_number, width, last, min(start, end), end, style.paint, style.reset)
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
