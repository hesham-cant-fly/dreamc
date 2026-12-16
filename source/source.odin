package main

import "core:mem"
import "core:os"
import "core:strings"

// Source files, referred to by SourceId. NO_SOURCE, the largest SourceId, means
// "no file"; every other value is a real index, starting at 0.
//
// The manager owns a copy of every path and every file's text, so callers can
// free what they pass in. Texts live until source_manager_destroy, which means
// slices returned by source_text stay valid for the manager's lifetime.
// Offsets in a Span are byte offsets into the text of the file the Span names.

SourceId :: distinct u32

NO_SOURCE :: SourceId(max(u32))

SourceFile :: struct {
	path:        string,
	text:        string,
	line_starts: [dynamic]int, // byte offset of the first byte of every line
	// A #line directive renumbers the lines that follow it and may give the file
	// another name; both are what diagnostics and __LINE__ report (6.10.4).
	line_delta:  int,
	display:     string,
}

SourceManager :: struct {
	files:     [dynamic]SourceFile,
	allocator: mem.Allocator,
}

// Position is a 1-based line and a 1-based byte column.
Position :: struct {
	line:   int,
	column: int,
}

source_manager_init :: proc(manager: ^SourceManager, allocator := context.allocator) {
	manager^ = {}
	manager.allocator = allocator
	manager.files = make([dynamic]SourceFile, allocator)
}

source_manager_destroy :: proc(manager: ^SourceManager) {
	for &file in manager.files {
		delete(file.path, manager.allocator)
		delete(file.text, manager.allocator)
		// The name a #line gave the file is the manager's too.
		delete(file.display, manager.allocator)
		delete(file.line_starts)
	}
	delete(manager.files)
	manager^ = {}
}

// source_add registers a file from text already in memory.
source_add :: proc(manager: ^SourceManager, path, text: string) -> SourceId {
	file := SourceFile {
		path        = strings.clone(path, manager.allocator),
		text        = strings.clone(text, manager.allocator),
		line_starts = make([dynamic]int, manager.allocator),
	}
	append(&file.line_starts, 0)
	for i in 0 ..< len(file.text) {
		if file.text[i] == '\n' {
			append(&file.line_starts, i + 1)
		}
	}
	id := SourceId(len(manager.files))
	append(&manager.files, file)
	return id
}

// source_load reads a file from disk and registers it.
source_load :: proc(manager: ^SourceManager, path: string) -> (SourceId, os.Error) {
	data, err := os.read_entire_file(path, manager.allocator)
	if err != nil {
		return NO_SOURCE, err
	}
	defer delete(data, manager.allocator)
	return source_add(manager, path, string(data)), nil
}

source_valid :: proc(manager: ^SourceManager, id: SourceId) -> bool {
	return id != NO_SOURCE && int(id) < len(manager.files)
}

source_get :: proc(manager: ^SourceManager, id: SourceId) -> ^SourceFile {
	assert(source_valid(manager, id))
	return &manager.files[id]
}

source_path :: proc(manager: ^SourceManager, id: SourceId) -> string {
	file := source_get(manager, id)
	if len(file.display) > 0 {
		return file.display
	}
	return file.path
}

// source_raw_line is the line of the file that a reported line number came from,
// since a #line directive may have renumbered the lines after it.
source_raw_line :: proc(manager: ^SourceManager, id: SourceId, line: int) -> int {
	raw := line - source_get(manager, id).line_delta
	return clamp(raw, 1, source_line_count(manager, id))
}

source_text :: proc(manager: ^SourceManager, id: SourceId) -> string {
	return source_get(manager, id).text
}

source_line_count :: proc(manager: ^SourceManager, id: SourceId) -> int {
	return len(source_get(manager, id).line_starts)
}

// source_position turns a byte offset into a line and column. An offset equal to
// the length of the file (where Eof sits) is allowed.
source_position :: proc(manager: ^SourceManager, id: SourceId, offset: int) -> Position {
	file := source_get(manager, id)
	assert(0 <= offset && offset <= len(file.text))
	// Binary search for the number of line starts at or before offset. That
	// count is the 1-based number of the line holding offset.
	low, high := 0, len(file.line_starts)
	for low < high {
		middle := low + (high - low) / 2
		if file.line_starts[middle] <= offset {
			low = middle + 1
		} else {
			high = middle
		}
	}
	line := low
	return Position{line = line, column = offset - file.line_starts[line - 1] + 1}
}

// source_line_text returns the text of a 1-based line, without its newline.
source_line_text :: proc(manager: ^SourceManager, id: SourceId, reported: int) -> string {
	file := source_get(manager, id)
	// The line number may have come from a #line directive, so it is mapped back
	// to the line of the file it really is.
	line := source_raw_line(manager, id, reported)
	start := file.line_starts[line - 1]
	end := len(file.text)
	if line < len(file.line_starts) {
		end = file.line_starts[line] - 1 // drop the '\n'
	}
	text := file.text[start:end]
	if strings.has_suffix(text, "\r") {
		text = text[:len(text) - 1]
	}
	return text
}

// Span is a half-open byte range [start, end) in one source file. It is the
// location type used by tokens, AST nodes and diagnostics. A span with source
// NO_SOURCE refers to no file and can not be resolved to lines or text.
Span :: struct {
	source: SourceId,
	start:  int,
	end:    int,
}

// span_valid reports whether the span names a known file and lies inside it.
span_valid :: proc(manager: ^SourceManager, span: Span) -> bool {
	if !source_valid(manager, span.source) {
		return false
	}
	return 0 <= span.start && span.start <= span.end && span.end <= len(source_text(manager, span.source))
}

span_length :: proc(span: Span) -> int {
	return span.end - span.start
}

// span_join returns the smallest span covering both a and b, which must be in
// the same file.
span_join :: proc(a, b: Span) -> Span {
	assert(a.source == b.source)
	return Span{source = a.source, start = min(a.start, b.start), end = max(a.end, b.end)}
}

// span_string returns the text a span covers.
span_string :: proc(manager: ^SourceManager, span: Span) -> string {
	assert(span_valid(manager, span))
	return source_text(manager, span.source)[span.start:span.end]
}

// The 1-based line and column of the first byte of the span.
span_start_line :: proc(manager: ^SourceManager, span: Span) -> int {
	return source_position(manager, span.source, span.start).line + source_get(manager, span.source).line_delta
}

span_start_column :: proc(manager: ^SourceManager, span: Span) -> int {
	return source_position(manager, span.source, span.start).column
}

// The line and column of the end of the span. The end is exclusive, so the
// column is the one just after the last byte the span covers.
span_end_line :: proc(manager: ^SourceManager, span: Span) -> int {
	return source_position(manager, span.source, span.end).line + source_get(manager, span.source).line_delta
}

span_end_column :: proc(manager: ^SourceManager, span: Span) -> int {
	return source_position(manager, span.source, span.end).column
}
