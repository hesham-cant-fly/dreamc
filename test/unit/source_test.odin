package unit

import "core:os"
import "core:testing"
import dreamc "dreamc:."

@(test)
test_ids_start_at_zero_and_are_distinct :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	a := dreamc.source_add(&manager, "a.c", "int a;")
	b := dreamc.source_add(&manager, "b.c", "int b;")
	testing.expect_value(t, a, dreamc.SourceId(0))
	testing.expect_value(t, b, dreamc.SourceId(1))
	testing.expect_value(t, dreamc.NO_SOURCE, dreamc.SourceId(max(u32)))
	testing.expect(t, a != dreamc.NO_SOURCE)
	testing.expect(t, dreamc.source_valid(&manager, a))
	testing.expect(t, dreamc.source_valid(&manager, b))
	testing.expect(t, !dreamc.source_valid(&manager, dreamc.NO_SOURCE))
	testing.expect(t, !dreamc.source_valid(&manager, dreamc.SourceId(2)))
}

@(test)
test_path_and_text :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	a := dreamc.source_add(&manager, "a.c", "int a;")
	b := dreamc.source_add(&manager, "dir/b.c", "int b;\n")
	testing.expect_value(t, dreamc.source_path(&manager, a), "a.c")
	testing.expect_value(t, dreamc.source_text(&manager, a), "int a;")
	testing.expect_value(t, dreamc.source_path(&manager, b), "dir/b.c")
	testing.expect_value(t, dreamc.source_text(&manager, b), "int b;\n")
}

@(test)
test_manager_keeps_its_own_copy :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	buffer := []u8{'i', 'n', 't'}
	id := dreamc.source_add(&manager, "a.c", string(buffer))
	buffer[0] = 'X'
	testing.expect_value(t, dreamc.source_text(&manager, id), "int")
}

@(test)
test_slice_by_span :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	id := dreamc.source_add(&manager, "a.c", "int main(void)")
	testing.expect_value(t, dreamc.span_string(&manager, {source = id, start = 4, end = 8}), "main")
	testing.expect_value(t, dreamc.span_string(&manager, {source = id, start = 0, end = 0}), "")
	testing.expect_value(t, dreamc.span_string(&manager, {source = id, start = 0, end = 14}), "int main(void)")
}

@(test)
test_position :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	//                                  0123 4567 89
	id := dreamc.source_add(&manager, "a.c", "ab\ncd\n\nef")
	testing.expect_value(t, dreamc.source_position(&manager, id, 0), dreamc.Position{1, 1})
	testing.expect_value(t, dreamc.source_position(&manager, id, 1), dreamc.Position{1, 2})
	testing.expect_value(t, dreamc.source_position(&manager, id, 2), dreamc.Position{1, 3}) // the '\n' itself
	testing.expect_value(t, dreamc.source_position(&manager, id, 3), dreamc.Position{2, 1})
	testing.expect_value(t, dreamc.source_position(&manager, id, 4), dreamc.Position{2, 2})
	testing.expect_value(t, dreamc.source_position(&manager, id, 6), dreamc.Position{3, 1}) // empty line
	testing.expect_value(t, dreamc.source_position(&manager, id, 7), dreamc.Position{4, 1})
	testing.expect_value(t, dreamc.source_position(&manager, id, 8), dreamc.Position{4, 2})
	testing.expect_value(t, dreamc.source_position(&manager, id, 9), dreamc.Position{4, 3}) // Eof
}

@(test)
test_position_in_empty_and_single_line_files :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	empty := dreamc.source_add(&manager, "empty.c", "")
	testing.expect_value(t, dreamc.source_position(&manager, empty, 0), dreamc.Position{1, 1})
	testing.expect_value(t, dreamc.source_line_count(&manager, empty), 1)

	one := dreamc.source_add(&manager, "one.c", "abc")
	testing.expect_value(t, dreamc.source_position(&manager, one, 3), dreamc.Position{1, 4})
}

@(test)
test_position_with_trailing_newline :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	id := dreamc.source_add(&manager, "a.c", "a\n")
	testing.expect_value(t, dreamc.source_line_count(&manager, id), 2)
	testing.expect_value(t, dreamc.source_position(&manager, id, 2), dreamc.Position{2, 1})
}

@(test)
test_position_over_many_lines :: proc(t: ^testing.T) {
	// Longer than a handful of lines, so the binary search takes several steps.
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	text := make([dynamic]u8)
	defer delete(text)
	for _ in 0 ..< 100 {
		append(&text, 'x', 'y', '\n')
	}
	id := dreamc.source_add(&manager, "long.c", string(text[:]))
	testing.expect_value(t, dreamc.source_line_count(&manager, id), 101)
	for line in 1 ..= 100 {
		offset := (line - 1) * 3
		testing.expect_value(t, dreamc.source_position(&manager, id, offset), dreamc.Position{line, 1})
		testing.expect_value(t, dreamc.source_position(&manager, id, offset + 1), dreamc.Position{line, 2})
	}
}

@(test)
test_line_text :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	id := dreamc.source_add(&manager, "a.c", "ab\r\ncd\n\nef")
	testing.expect_value(t, dreamc.source_line_text(&manager, id, 1), "ab") // CR dropped
	testing.expect_value(t, dreamc.source_line_text(&manager, id, 2), "cd")
	testing.expect_value(t, dreamc.source_line_text(&manager, id, 3), "")
	testing.expect_value(t, dreamc.source_line_text(&manager, id, 4), "ef") // no trailing newline
}

@(test)
test_load_from_disk :: proc(t: ^testing.T) {
	os.make_directory_all(".build")
	path := ".build/source_manager_test.c"
	write_err := os.write_entire_file(path, "int x;\nint y;\n")
	testing.expect(t, write_err == nil)
	defer os.remove(path)

	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	id, err := dreamc.source_load(&manager, path)
	testing.expect(t, err == nil)
	testing.expect(t, id != dreamc.NO_SOURCE)
	testing.expect_value(t, dreamc.source_text(&manager, id), "int x;\nint y;\n")
	testing.expect_value(t, dreamc.source_path(&manager, id), path)
	testing.expect_value(t, dreamc.source_line_count(&manager, id), 3)
}

@(test)
test_load_missing_file :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)

	id, err := dreamc.source_load(&manager, ".build/does_not_exist.c")
	testing.expect(t, err != nil)
	testing.expect_value(t, id, dreamc.NO_SOURCE)
	testing.expect(t, !dreamc.source_valid(&manager, dreamc.SourceId(0))) // nothing was registered
}

@(test)
test_span_lines_and_columns :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "a.c", "int a;\nchar *b;\n")

	// "char" on line 2.
	span := dreamc.Span{source = id, start = 7, end = 11}
	testing.expect_value(t, dreamc.span_start_line(&manager, span), 1 + 1)
	testing.expect_value(t, dreamc.span_start_column(&manager, span), 1)
	testing.expect_value(t, dreamc.span_end_line(&manager, span), 2)
	testing.expect_value(t, dreamc.span_end_column(&manager, span), 5)
	testing.expect_value(t, dreamc.span_string(&manager, span), "char")

	// From "a;" on line 1 to "char" on line 2.
	multi := dreamc.Span{source = id, start = 4, end = 11}
	testing.expect_value(t, dreamc.span_start_line(&manager, multi), 1)
	testing.expect_value(t, dreamc.span_start_column(&manager, multi), 5)
	testing.expect_value(t, dreamc.span_end_line(&manager, multi), 2)
	testing.expect_value(t, dreamc.span_end_column(&manager, multi), 5)
}

@(test)
test_span_valid_join_length :: proc(t: ^testing.T) {
	manager: dreamc.SourceManager
	dreamc.source_manager_init(&manager)
	defer dreamc.source_manager_destroy(&manager)
	id := dreamc.source_add(&manager, "a.c", "abcdef")

	testing.expect(t, dreamc.span_valid(&manager, {source = id, start = 0, end = 6}))
	testing.expect(t, !dreamc.span_valid(&manager, {source = id, start = 0, end = 7}))
	testing.expect(t, !dreamc.span_valid(&manager, {source = id, start = 4, end = 2}))
	testing.expect(t, !dreamc.span_valid(&manager, {source = dreamc.NO_SOURCE, start = 0, end = 0}))

	joined := dreamc.span_join({source = id, start = 4, end = 5}, {source = id, start = 1, end = 2})
	testing.expect_value(t, joined, dreamc.Span{source = id, start = 1, end = 5})
	testing.expect_value(t, dreamc.span_length(joined), 4)
}
