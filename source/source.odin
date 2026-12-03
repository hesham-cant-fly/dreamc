package main

import "core:mem"
import "core:os"
import "core:strings"

// Source files, referred to by SourceId. Index 0 is reserved: NO_SOURCE.
//
// The manager owns a copy of every path and every file's text, so callers can
// free what they pass in. Texts live until source_manager_destroy, which means
// slices returned by source_text stay valid for the manager's lifetime.
// Offsets in a Span are byte offsets into the text of one file.

SourceId :: distinct u32

NO_SOURCE :: SourceId(0)

SourceFile :: struct {
	path:        string,
	text:        string,
	line_starts: [dynamic]int, // byte offset of the first byte of every line
}

SourceManager :: struct {
	files:     [dynamic]SourceFile, // files[0] is the reserved NO_SOURCE slot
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
	append(&manager.files, SourceFile{})
}

source_manager_destroy :: proc(manager: ^SourceManager) {
	for &file in manager.files {
		delete(file.path, manager.allocator)
		delete(file.text, manager.allocator)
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
	return source_get(manager, id).path
}

source_text :: proc(manager: ^SourceManager, id: SourceId) -> string {
	return source_get(manager, id).text
}

source_line_count :: proc(manager: ^SourceManager, id: SourceId) -> int {
	return len(source_get(manager, id).line_starts)
}

// source_slice returns the text a span covers in the given file.
source_slice :: proc(manager: ^SourceManager, id: SourceId, span: Span) -> string {
	text := source_text(manager, id)
	assert(0 <= span.start && span.start <= span.end && span.end <= len(text))
	return text[span.start:span.end]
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
source_line_text :: proc(manager: ^SourceManager, id: SourceId, line: int) -> string {
	file := source_get(manager, id)
	assert(1 <= line && line <= len(file.line_starts))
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
