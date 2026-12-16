package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

// C11 preprocessor (ISO/IEC 9899:2011 6.10), the part between the lexer and the
// parser. It has the same shape as the lexer: a ring buffer of tokens that the
// consumer drains with pp_next and pp_peek, refilled when it runs empty. The
// parser never sees a directive or a macro.
//
// Done so far: #define and #undef of object-like macros (with rescanning and
// the rule that a macro is not expanded inside its own expansion), the
// conditionals #if #ifdef #ifndef #elif #else #endif with a constant
// expression evaluator, #error and #warning. #pragma is ignored. #line is
// reported and ignored, except #pragma once. #include works with "file" and
// <file> (also through a macro), searched in the directory of the including
// file (quoted form only) and then in include_dirs, which are the -I options.
// There is no built-in search path. Macros, object-like and function-like
// (#, ##, __VA_ARGS__, __VA_OPT__), are expanded in macro.odin. Not done yet:
// predefined macros.
//
// Directives are read line by line straight from the lexer, which is told not
// to scan ahead (fill_limit is 1), so the lexer never scans text before the
// preprocessor knows whether it is skipped. Text in a skipped group is scanned
// quietly: stray quotes in prose are not errors there.

PP_BUFFER_SIZE :: 64

Macro :: struct {
	name:     StringId,
	body:     []Token, // owned by the macro
	span:     Span, // the name in the #define
	function: bool, // function-like: #define F(a, b) ...
	params:   []StringId, // owned by the macro. The variadic one, if any, is last.
	variadic: bool,
}

// Placeholder for an empty operand of ## (C11 6.10.3.3), a token with no text.
// It never leaves the expansion of one macro use.
PLACEMARKER :: TokenKind.LineEnd

// Cond is one open #if group.
Cond :: struct {
	span:          Span, // the #if, #ifdef or #ifndef
	parent_active: bool, // the group around this one is being read
	taking:        bool, // the current branch is being read
	taken:         bool, // a branch was already read (or the group is skipped)
	seen_else:     bool,
}

// Expander is a source of tokens that macros are expanded in. The tokens that
// are waiting (the result of an expansion, or a token that was read to see if
// a ( follows a macro name) are on `stack`, the next one on top. When the stack
// is empty a file expander reads the source files, which is where directives
// are carried out; any other one is at its end.
Expander :: struct {
	stack:      [dynamic]Token,
	from_files: bool,
	// Line break and spacing of macro uses that expanded to nothing, handed to
	// the next token so the output keeps its shape.
	pend_line:  bool,
	pend_space: bool,
}

// Arg is an argument of a function-like macro use.
Arg :: struct {
	raw:      [dynamic]Token, // as written
	expanded: [dynamic]Token, // fully macro-expanded, made when first needed
	done:     bool,
}

// IncludeFile is a file being read: the main file, or one that an #include
// opened. The lexer of the innermost one is pp.lexer.
IncludeFile :: struct {
	lexer:       ^Lexer,
	cond_base:   int, // len(pp.conds) when the file was entered
	// Detection of the include guard idiom, a file that is nothing but
	// #ifndef X ... #endif. 0: nothing seen yet, 1: inside the guard, 2: the
	// guard closed at the end of the file, 3: not a guard.
	guard_state: int,
	guard:       StringId,
	guard_depth: int, // len(pp.conds) inside the guard
}

Preprocessor :: struct {
	diags:              ^Diagnostics,
	pool:               ^Pool,
	lexer:              ^Lexer, // of the file being read
	main:               SourceId,
	// The standard the file is written in, which __STDC_VERSION__ reports.
	standard:           Standard,
	files:              [dynamic]IncludeFile,
	// The -I directories, searched in order. Set it after pp_init.
	include_dirs:       []string,
	loaded:             map[string]SourceId, // absolute path to the file, so a file is read once
	once:               map[SourceId]bool, // files with #pragma once
	guards:             map[SourceId]StringId, // files wrapped in an include guard, and its macro
	macros:             map[StringId]Macro,
	conds:              [dynamic]Cond,
	ex:                 Expander, // the output
	line:               [dynamic]Token, // scratch for the rest of a directive line
	// The hide sets of the tokens (Token.hide): the names of the macros whose
	// expansion a token comes out of, so it is not expanded again. Sorted. Set
	// 0 is the empty set.
	hide_sets:          [dynamic][]StringId,
	hide_index:         map[string]u32,
	// The date and the time of this translation, which __DATE__ and __TIME__
	// expand to (6.10.8).
	date:               string,
	clock:              string,
	buffer:             [PP_BUFFER_SIZE]Token,
	head:               int,
	count:              int,
	done:               bool,
}

// pp_init preprocesses the file `id` of diags.manager. Names go into pool,
// which must outlive the tokens.
pp_init :: proc(pp: ^Preprocessor, diags: ^Diagnostics, id: SourceId, pool: ^Pool, standard: Standard = .C11) {
	pp^ = {}
	pp.standard = standard
	pp.diags = diags
	pp.pool = pool
	pp.main = id
	pp.ex.from_files = true
	append(&pp.hide_sets, nil)
	pp_set_date_time(pp)
	pp_define_predefined(pp)
	push_file(pp, id)
	if absolute, error := os.get_absolute_path(source_path(diags.manager, id), context.temp_allocator); error == nil {
		pp.loaded[strings.clone(absolute)] = id
	}
}

// pp_set_date_time records the date and the time of this translation.
@(private = "file")
pp_set_date_time :: proc(pp: ^Preprocessor) {
	now := time.now()
	year, month, day := time.date(now)
	hour, minute, second := time.clock(now)
	pp.date = fmt.tprintf("%s %2d %d", MONTH_NAMES[int(month) - 1], day, year)
	pp.clock = fmt.tprintf("%02d:%02d:%02d", hour, minute, second)
}

MONTH_NAMES := [12]string{"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}

// push_file starts reading the file `id`.
@(private = "file")
push_file :: proc(pp: ^Preprocessor, id: SourceId) {
	lexer := new(Lexer)
	lexer_init(lexer, pp.diags, id, pp.pool)
	lexer.fill_limit = 1
	lexer.abort_at_eof = false
	lexer.line_only = true
	append(&pp.files, IncludeFile{lexer = lexer, cond_base = len(pp.conds)})
	pp.lexer = lexer
}

pp_destroy :: proc(pp: ^Preprocessor) {
	for _, macro in pp.macros {
		delete(macro.body)
		delete(macro.params)
	}
	for set in pp.hide_sets {
		delete(set)
	}
	delete(pp.hide_sets)
	delete(pp.hide_index)
	delete(pp.ex.stack)
	delete(pp.macros)
	for file in pp.files {
		free(file.lexer)
	}
	delete(pp.files)
	for path in pp.loaded {
		delete(path)
	}
	delete(pp.loaded)
	delete(pp.once)
	delete(pp.guards)
	delete(pp.conds)
	delete(pp.line)
	pp^ = {}
}

// pp_text returns the source text of a token. For a token from a macro
// expansion that is the spelling in the macro body.
pp_text :: proc(pp: ^Preprocessor, token: Token) -> string {
	// The text of a token is the source without its line splices, which phase 2
	// deleted before the source was cut into tokens (5.1.1.2).
	return splice_free(pp.pool, span_string(pp.diags.manager, token.span))
}

// pp_location returns where a token should be reported: the place in the file
// for a plain token, the place of the macro use for an expanded one.
pp_location :: proc(token: Token) -> Span {
	return token.expanded ? token.use : token.span
}

// pp_peek returns the token `ahead` places in front of the next one. ahead must
// be below PP_BUFFER_SIZE. Past the end it returns Eof.
pp_peek :: proc(pp: ^Preprocessor, ahead := 0) -> Token {
	assert(ahead >= 0 && ahead < PP_BUFFER_SIZE)
	if pp.count <= ahead {
		pp_fill(pp)
	}
	if ahead >= pp.count {
		return pp_eof_token(pp)
	}
	return pp.buffer[(pp.head + ahead) % PP_BUFFER_SIZE]
}

// pp_next consumes and returns the next token. Once the source is used up it
// keeps returning Eof.
pp_next :: proc(pp: ^Preprocessor) -> Token {
	if pp.count == 0 {
		pp_fill(pp)
	}
	if pp.count == 0 {
		return pp_eof_token(pp)
	}
	token := pp.buffer[pp.head]
	pp.head = (pp.head + 1) % PP_BUFFER_SIZE
	pp.count -= 1
	return token
}

pp_ended :: proc(pp: ^Preprocessor) -> bool {
	return pp_peek(pp).kind == .Eof
}

@(private = "file")
pp_eof_token :: proc(pp: ^Preprocessor) -> Token {
	end := len(pp.lexer.source)
	return Token{kind = .Eof, span = Span{source = pp.lexer.id, start = end, end = end}, name = NULL_STRING, at_line_start = true}
}

@(private = "file")
pp_fill :: proc(pp: ^Preprocessor) {
	for pp.count < PP_BUFFER_SIZE && !pp.done {
		token := pp_scan(pp)
		pp.buffer[(pp.head + pp.count) % PP_BUFFER_SIZE] = token
		pp.count += 1
		if token.kind == .Eof {
			pp.done = true
			diag_abort_if_errors(pp.diags)
		}
	}
}

@(private = "file")
pp_skipping :: proc(pp: ^Preprocessor) -> bool {
	if len(pp.conds) == 0 {
		return false
	}
	cond := pp.conds[len(pp.conds) - 1]
	return !(cond.parent_active && cond.taking)
}

// pp_scan returns the next token of the output.
@(private = "file")
pp_scan :: proc(pp: ^Preprocessor) -> Token {
	for {
		token, _ := ex_next(pp, &pp.ex)
		if token.kind == .Eof {
			return token
		}
		if expand_one(pp, &pp.ex, token) {
			continue
		}
		if token.kind == .Identifier && pp_text(pp, token) == "_Pragma" {
			pp_pragma_operator(pp)
			continue
		}
		return ex_take_pending(&pp.ex, token)
	}
}

// lex_token returns the next token of the source files: it carries out the
// directives, leaves the files that are used up and drops the text of skipped
// groups. At the end of the main file it returns Eof, again and again.
lex_token :: proc(pp: ^Preprocessor) -> Token {
	for {
		skipping := pp_skipping(pp)
		pp.lexer.quiet = skipping
		token := lexer_next(pp.lexer)
		switch token_state(pp, token, skipping) {
		case .eof:
			return token
		case .left_file, .drop:
			continue
		case .directive:
			handle_directive(pp, token)
		case .pragma:
			handle_pragma_operator(pp)
		case .keep:
			return token
		}
	}
}

// TokenState says what the reader does after one token of the source.
@(private = "file")
TokenState :: enum {
	keep,      // hand the token to the caller
	drop,      // it is not part of the program text
	directive, // it starts a directive line
	left_file, // the file that held it is used up
	pragma,    // it is _Pragma, which is a pragma written as an operator
	eof,       // the main file is used up
}

// token_state says what to do with one token of the source files.
@(private = "file")
token_state :: proc(pp: ^Preprocessor, token: Token, skipping: bool) -> TokenState {
	#partial switch token.kind {
	case .Eof:
		return end_of_file(pp, token)
	case .LineEnd:
		return .drop
	case .Hash:
		if token.at_line_start {
			return .directive
		}
	case .Identifier:
		// _Pragma is the operator form of #pragma and may stand anywhere a
		// directive could (6.10.9).
		if pp_text(pp, token) == "_Pragma" {
			return .pragma
		}
	}
	note_guard_text(pp)
	if skipping {
		return .drop
	}
	return .keep
}

// end_of_file reports the conditionals a file left open and leaves the file when
// another one included it.
@(private = "file")
end_of_file :: proc(pp: ^Preprocessor, token: Token) -> TokenState {
	report_open_conditionals(pp)
	if len(pp.files) == 1 {
		return .eof
	}
	close_file(pp)
	return .left_file
}

// report_open_conditionals reports the #if of the current file that was never
// closed, and drops it.
@(private = "file")
report_open_conditionals :: proc(pp: ^Preprocessor) {
	file := &pp.files[len(pp.files) - 1]
	for cond in pp.conds[file.cond_base:] {
		diag_error(pp.diags, cond.span, "unterminated conditional directive")
	}
	resize(&pp.conds, file.cond_base)
}

// close_file drops the include guard and the lexer of a file that is used up,
// and returns to the file that included it.
@(private = "file")
close_file :: proc(pp: ^Preprocessor) {
	file := &pp.files[len(pp.files) - 1]
	if file.guard_state == 2 {
		pp.guards[file.lexer.id] = file.guard
	}
	free(file.lexer)
	pop(&pp.files)
	if len(pp.diags.includes) > 0 {
		pop(&pp.diags.includes)
	}
	pp.lexer = pp.files[len(pp.files) - 1].lexer
}

// note_guard_text records that a file has text outside its include guard.
@(private = "file")
note_guard_text :: proc(pp: ^Preprocessor) {
	file := &pp.files[len(pp.files) - 1]
	if file.guard_state == 0 {
		file.guard_state = 3 // text before the guard
	}
}

// ident_key returns the interned name of an identifier or a keyword (macros
// can have a keyword's name). ok is false for any other token.
ident_key :: proc(pp: ^Preprocessor, token: Token) -> (key: StringId, ok: bool) {
	if token.kind == .Identifier {
		return token.name, true
	}
	if token_is_keyword(token.kind) {
		return pool_intern_string(pp.pool, pp_text(pp, token)), true
	}
	return NULL_STRING, false
}

is_identifier_like :: proc(token: Token) -> bool {
	return token.kind == .Identifier || token_is_keyword(token.kind)
}

// collect_line reads the rest of the directive line into pp.line.
collect_line :: proc(pp: ^Preprocessor) -> []Token {
	clear(&pp.line)
	for !lexer_line_ends(pp.lexer) {
		if token := lexer_next(pp.lexer); token.kind != .LineEnd {
			append(&pp.line, token)
		}
	}
	return pp.line[:]
}

// skip_line_rest drops the rest of the directive line, without complaints.
@(private = "file")
skip_line_rest :: proc(pp: ^Preprocessor) {
	pp.lexer.quiet = true
	for !lexer_line_ends(pp.lexer) {
		lexer_next(pp.lexer)
	}
}

// warn_extra warns about tokens after a directive that takes none.
@(private = "file")
warn_extra :: proc(pp: ^Preprocessor, directive: string, enabled: bool) {
	rest := collect_line(pp)
	if enabled && len(rest) > 0 {
		span := span_join(rest[0].span, rest[len(rest) - 1].span)
		diag_warning(pp.diags, span, "extra tokens at end of #%s directive", directive)
	}
}

@(private = "file")
handle_directive :: proc(pp: ^Preprocessor, hash: Token) {
	if lexer_line_ends(pp.lexer) {
		return // the null directive, a # alone on its line
	}
	// Whether the group being read is skipped is decided before the directive
	// runs, because a conditional changes it.
	skipping := pp_skipping(pp)
	name_token := lexer_next(pp.lexer)
	name := pp_text(pp, name_token)
	span := span_join(hash.span, name_token.span)
	file := &pp.files[len(pp.files) - 1]
	if file.guard_state == 0 && name != "ifndef" {
		file.guard_state = 3
	}
	include := directive_run(pp, name, span, name_token, file, skipping)
	skip_line_rest(pp)
	guard_close(pp, file)
	if include.ok {
		do_include(pp, include)
	}
}

// directive_run carries out the one directive the parser is looking at. Each
// directive has its own procedure; this is the table that picks it.
directive_run :: proc(
	pp: ^Preprocessor,
	name: string,
	span: Span,
	name_token: Token,
	file: ^IncludeFile,
	skipping: bool,
) -> (include: Include) {
	switch name {
	case "if", "ifdef", "ifndef":
		directive_conditional(pp, name, span, file, skipping)
	case "elif":
		directive_elif(pp, span, file)
	case "else":
		directive_else(pp, name, span, file)
	case "endif":
		directive_endif(pp, span, file)
	case "define":
		if !skipping {
			directive_define(pp, span)
		}
	case "undef":
		if !skipping {
			directive_undef(pp, span)
		}
	case "include":
		if !skipping {
			include = read_include(pp, span, name_token)
		}
	case "line":
		if !skipping {
			directive_line(pp, span)
		}
	case "pragma":
		directive_pragma(pp, file, skipping)
	case "error", "warning":
		directive_diagnostic(pp, name, span, name_token, skipping)
	case:
		if !skipping {
			diag_error(pp.diags, name_token.span, "invalid preprocessing directive #%s", name)
		}
	}
	return include
}

// directive_conditional reads #if, #ifdef and #ifndef.
directive_conditional :: proc(pp: ^Preprocessor, name: string, span: Span, file: ^IncludeFile, skipping: bool) {
	if skipping {
		skip_line_rest(pp)
		push_cond(pp, span, false)
		return
	}
	if name == "if" {
		push_cond(pp, span, eval_if(pp, span))
		return
	}
	guard := NULL_STRING
	value := directive_defined(pp, name, span, &guard)
	push_cond(pp, span, value)
	guard_note(pp, file, guard)
}

// directive_defined reads the macro name of an #ifdef or #ifndef and returns
// whether the group is taken. It hands back the name for the include guard
// check, or NULL_STRING when the name was not an identifier.
directive_defined :: proc(pp: ^Preprocessor, name: string, span: Span, guard: ^StringId) -> bool {
	if lexer_line_ends(pp.lexer) {
		diag_error(pp.diags, span, "macro name missing after #%s", name)
		return false
	}
	token := lexer_next(pp.lexer)
	key, ok := ident_key(pp, token)
	if !ok {
		diag_error(pp.diags, token.span, "macro name must be an identifier")
		return false
	}
	_, defined := pp.macros[key]
	guard^ = key
	warn_extra(pp, name, true)
	return name == "ifdef" ? defined : !defined
}

// guard_note records that a file may be wrapped in an include guard.
guard_note :: proc(pp: ^Preprocessor, file: ^IncludeFile, guard: StringId) {
	if file.guard_state != 0 {
		return
	}
	if guard != NULL_STRING && len(pp.conds) == file.cond_base + 1 {
		file.guard_state = 1
		file.guard = guard
		file.guard_depth = len(pp.conds)
		return
	}
	file.guard_state = 3
}

// guard_close notes that the #endif of a possible include guard was read, and
// decides whether it was one: it is when nothing follows it in the file.
guard_close :: proc(pp: ^Preprocessor, file: ^IncludeFile) {
	if file.guard_state != 1 || len(pp.conds) >= file.guard_depth {
		return
	}
	lexer_line_ends(file.lexer)
	file.guard_state = file.lexer.pos >= len(file.lexer.source) ? 2 : 3
}

// directive_elif reads #elif.
directive_elif :: proc(pp: ^Preprocessor, span: Span, file: ^IncludeFile) {
	if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
		diag_error(pp.diags, span, "#elif without #if")
		return
	}
	index := len(pp.conds) - 1
	if file.guard_state == 1 && len(pp.conds) == file.guard_depth {
		file.guard_state = 3
	}
	if pp.conds[index].seen_else {
		diag_error(pp.diags, span, "#elif after #else")
		pp.conds[index].taking = false
		return
	}
	if !pp.conds[index].parent_active || pp.conds[index].taken {
		pp.conds[index].taking = false
		return
	}
	value := eval_if(pp, span)
	pp.conds[index].taking = value
	pp.conds[index].taken = value
}

// directive_else reads #else.
directive_else :: proc(pp: ^Preprocessor, name: string, span: Span, file: ^IncludeFile) {
	if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
		diag_error(pp.diags, span, "#else without #if")
		return
	}
	index := len(pp.conds) - 1
	if file.guard_state == 1 && len(pp.conds) == file.guard_depth {
		file.guard_state = 3
	}
	warn_extra(pp, name, pp.conds[index].parent_active)
	if pp.conds[index].seen_else {
		diag_error(pp.diags, span, "#else after #else")
		pp.conds[index].taking = false
	} else {
		pp.conds[index].taking = pp.conds[index].parent_active && !pp.conds[index].taken
		pp.conds[index].taken = true
	}
	pp.conds[index].seen_else = true
}

// directive_endif reads #endif.
directive_endif :: proc(pp: ^Preprocessor, span: Span, file: ^IncludeFile) {
	if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
		diag_error(pp.diags, span, "#endif without #if")
		return
	}
	warn_extra(pp, "endif", pp.conds[len(pp.conds) - 1].parent_active)
	pop(&pp.conds)
}

// directive_pragma reads #pragma, of which only "once" means something so far.
// directive_line carries out #line: the line after it is numbered as given, and
// the file may be given another name for what follows (6.10.4).
@(private = "file")
directive_line :: proc(pp: ^Preprocessor, span: Span) {
	file := &pp.files[len(pp.files) - 1]
	number, ok := pp_line_number(pp)
	if !ok {
		diag_error(pp.diags, span, "#line expects a line number")
		skip_line_rest(pp)
		return
	}
	// The file name, when there is one, comes next, and nothing after it (6.10.4p3).
	// The rest of the line is read before the line numbering changes, so that a
	// report about it names the place the program wrote.
	display: string
	renamed := false
	if !lexer_line_ends(pp.lexer) {
		if token := lexer_next(pp.lexer); token.kind == .String {
			// The spelling of a string literal keeps its quotes, and the name of the
			// file is what is between them.
			name := pp_text(pp, token)
			// The source manager owns the name, and a second #line puts away the one
			// the first gave.
			display = strings.clone(strings.trim(name, "\""), pp.diags.manager.allocator)
			renamed = true
		}
	}
	if !lexer_line_ends(pp.lexer) {
		// The token that follows is read to point at it, and the rest of the line
		// goes with it.
		diag_error(pp.diags, pp_location(lexer_next(pp.lexer)), "extra tokens at the end of the directive")
	}
	// The next line is the one the directive names.
	raw := source_position(pp.diags.manager, file.lexer.id, span.start).line
	source := source_get(pp.diags.manager, file.lexer.id)
	source.line_delta = int(number) - raw - 1
	if renamed {
		if len(source.display) > 0 {
			delete(source.display, pp.diags.manager.allocator)
		}
		source.display = display
	}
	skip_line_rest(pp)
}

// pp_line_number reads the number of a #line directive.
@(private = "file")
pp_line_number :: proc(pp: ^Preprocessor) -> (number: i64, ok: bool) {
	token := lexer_next(pp.lexer)
	if token.kind != .Integer {
		return 0, false
	}
	parsed, error := number_parse(pp_text(pp, token))
	if _, failed := error.?; failed {
		return 0, false
	}
	return i64(parsed.value), true
}

// pp_pragma_operator carries out a _Pragma that came out of a macro expansion.
// Its tokens are read the way the program text is read, so they come from the
// expansion and not from the file (6.10.9).
@(private = "file")
pp_pragma_operator :: proc(pp: ^Preprocessor) {
	open := pp_scan(pp)
	if open.kind != .LParen {
		diag_error(pp.diags, open.span, "_Pragma expects ( \"...\" )")
		return
	}
	text := pp_scan(pp)
	if text.kind != .String {
		diag_error(pp.diags, text.span, "_Pragma expects a string literal")
		return
	}
	if strings.trim(pp_text(pp, text), "\"") == "once" {
		pp.once[pp.lexer.id] = true
	}
	if close := pp_scan(pp); close.kind != .RParen {
		diag_error(pp.diags, close.span, "_Pragma expects )")
	}
}

// handle_pragma_operator carries out _Pragma ( "..." ), the operator form of
// #pragma: the string says what the directive would have said, so "once" means
// what #pragma once means (6.10.9). A pragma it does not know is ignored, as C
// says an implementation does (6.10.6).
@(private = "file")
handle_pragma_operator :: proc(pp: ^Preprocessor) {
	if open := lexer_next(pp.lexer); open.kind != .LParen {
		diag_error(pp.diags, open.span, "_Pragma expects ( \"...\" )")
		return
	}
	text := lexer_next(pp.lexer)
	if text.kind != .String {
		diag_error(pp.diags, text.span, "_Pragma expects a string literal")
		skip_line_rest(pp)
		return
	}
	if strings.trim(pp_text(pp, text), "\"") == "once" {
		pp.once[pp.lexer.id] = true
	}
	if close := lexer_next(pp.lexer); close.kind != .RParen {
		diag_error(pp.diags, close.span, "_Pragma expects )")
	}
}

directive_pragma :: proc(pp: ^Preprocessor, file: ^IncludeFile, skipping: bool) {
	if skipping || lexer_line_ends(pp.lexer) {
		return
	}
	token := lexer_next(pp.lexer)
	if pp_text(pp, token) == "once" {
		pp.once[file.lexer.id] = true
	}
}

// directive_diagnostic reads #error and #warning.
directive_diagnostic :: proc(pp: ^Preprocessor, name: string, span: Span, name_token: Token, skipping: bool) {
	if skipping {
		return
	}
	message := strings.trim_space(rest_of_line_text(pp, name_token.span.end))
	skip_line_rest(pp)
	if name == "error" {
		diag_error(pp.diags, span, "#error %s", message)
		return
	}
	diag_warning(pp.diags, span, "#warning %s", message)
}

push_cond :: proc(pp: ^Preprocessor, span: Span, value: bool) {
	parent := !pp_skipping(pp)
	append(&pp.conds, Cond{span = span, parent_active = parent, taking = parent && value, taken = value || !parent})
}

@(private = "file")
directive_define :: proc(pp: ^Preprocessor, span: Span) {
	name_token, key, ok := define_name(pp, span)
	if !ok {
		return
	}
	macro, valid := define_macro(pp, name_token, key)
	if !valid {
		return
	}
	define_store(pp, key, name_token, macro)
}

// define_name reads the name of the macro being defined, and checks that it is
// an identifier that may be used.
@(private = "file")
define_name :: proc(pp: ^Preprocessor, span: Span) -> (name_token: Token, key: StringId, ok: bool) {
	if lexer_line_ends(pp.lexer) {
		diag_error(pp.diags, span, "macro name missing")
		return {}, 0, false
	}
	name_token = lexer_next(pp.lexer)
	key, ok = ident_key(pp, name_token)
	if !ok {
		diag_error(pp.diags, name_token.span, "macro name must be an identifier")
		return {}, 0, false
	}
	if pp_text(pp, name_token) == "defined" {
		diag_error(pp.diags, name_token.span, "\"defined\" cannot be used as a macro name")
		return {}, 0, false
	}
	return name_token, key, true
}

// define_macro reads the parameters and the body of the macro being defined.
@(private = "file")
define_macro :: proc(pp: ^Preprocessor, name_token: Token, key: StringId) -> (macro: Macro, ok: bool) {
	rest := collect_line(pp)
	macro = Macro{name = key, span = name_token.span}
	start, valid := define_params(pp, &macro, rest)
	if !valid {
		return {}, false
	}
	macro.body = macro_body(rest[start:])
	if !check_macro_body(pp, macro) {
		delete(macro.body)
		delete(macro.params)
		return {}, false
	}
	return macro, true
}

// define_params reads the parameter list of a function-like macro, and returns
// where its body starts.
@(private = "file")
define_params :: proc(pp: ^Preprocessor, macro: ^Macro, rest: []Token) -> (start: int, ok: bool) {
	if len(rest) == 0 || rest[0].kind != .LParen || rest[0].space_before {
		return 0, true
	}
	macro.function = true
	params, end, valid := parse_macro_params(pp, rest, &macro.variadic)
	if !valid {
		return 0, false
	}
	macro.params = params
	return end, true
}

// macro_body copies the tokens of a replacement list, dropping the bookkeeping
// that belongs to the line they came from.
@(private = "file")
macro_body :: proc(rest: []Token) -> []Token {
	body := make([]Token, len(rest))
	for token, i in rest {
		body[i] = token
		body[i].at_line_start = false
		body[i].hide = 0
	}
	if len(body) > 0 {
		body[0].space_before = false
	}
	return body
}

// define_store puts the macro in the table, warning about a redefinition.
@(private = "file")
define_store :: proc(pp: ^Preprocessor, key: StringId, name_token: Token, macro: Macro) {
	if old, exists := pp.macros[key]; exists {
		if !same_macro(pp, old, macro) {
			diag_error(pp.diags, name_token.span, "'%s' is redefined with a different body", pp_text(pp, name_token))
		}
		delete(old.body)
		delete(old.params)
	}
	pp.macros[key] = macro
}

@(private = "file")
same_macro :: proc(pp: ^Preprocessor, a, b: Macro) -> bool {
	if a.function != b.function || a.variadic != b.variadic || len(a.params) != len(b.params) {
		return false
	}
	for i in 0 ..< len(a.params) {
		if a.params[i] != b.params[i] {
			return false
		}
	}
	return same_body(pp, a.body, b.body)
}

@(private = "file")
same_body :: proc(pp: ^Preprocessor, a, b: []Token) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0 ..< len(a) {
		if a[i].kind != b[i].kind || pp_text(pp, a[i]) != pp_text(pp, b[i]) || a[i].space_before != b[i].space_before {
			return false
		}
	}
	return true
}

@(private = "file")
directive_undef :: proc(pp: ^Preprocessor, span: Span) {
	if lexer_line_ends(pp.lexer) {
		diag_error(pp.diags, span, "macro name missing")
		return
	}
	token := lexer_next(pp.lexer)
	key, ok := ident_key(pp, token)
	if !ok {
		diag_error(pp.diags, token.span, "macro name must be an identifier")
		return
	}
	if old, exists := pp.macros[key]; exists {
		delete(old.body)
		delete(old.params)
		delete_key(&pp.macros, key)
	}
	warn_extra(pp, "undef", true)
}

// rest_of_line_text returns the source text from `start` to the end of the
// line, where a backslash before the line break continues the line.
@(private = "file")
rest_of_line_text :: proc(pp: ^Preprocessor, start: int) -> string {
	source := pp.lexer.source
	end := start
	for end < len(source) && source[end] != '\n' {
		if source[end] == '\\' && end + 1 < len(source) && source[end + 1] == '\n' {
			end += 1
		}
		end += 1
	}
	return source[start:end]
}

// Include is a parsed #include line.
@(private = "file")
Include :: struct {
	ok:     bool,
	name:   string,
	quoted: bool,
	span:   Span, // the header name, for errors
}

// read_include reads the header name of an #include line: "file", <file>, or
// tokens that a macro expands to. It leaves the rest of the line to the caller.
@(private = "file")
read_include :: proc(pp: ^Preprocessor, span: Span, name_token: Token) -> Include {
	start := skip_blanks(pp.lexer.source, name_token.span.end)
	if include, handled := include_quoted_name(pp, start); handled {
		// The file name is the whole directive: anything after it is a constraint
		// violation (6.10.2p4).
		if include.ok {
			pp.lexer.pos = include.span.end
			if len(collect_line(pp)) > 0 {
				diag_error(pp.diags, include.span, "extra tokens at the end of the #include directive")
			}
		}
		return include
	}
	line := collect_line(pp)
	if len(line) == 0 {
		diag_error(pp.diags, span, "#include expects \"FILENAME\" or <FILENAME>")
		return {}
	}
	return include_from_tokens(pp, line)
}

// skip_blanks returns the first position at or after start that is not a space
// or a tab.
@(private = "file")
skip_blanks :: proc(source: string, from: int) -> int {
	start := from
	for start < len(source) && (source[start] == ' ' || source[start] == '\t') {
		start += 1
	}
	return start
}

// include_quoted_name reads a "file" or <file> header name at start. handled is
// false when the line does not begin with one; a malformed name is reported.
@(private = "file")
include_quoted_name :: proc(pp: ^Preprocessor, start: int) -> (include: Include, handled: bool) {
	source := pp.lexer.source
	if start >= len(source) || (source[start] != '"' && source[start] != '<') {
		return {}, false
	}
	quoted := source[start] == '"'
	close_char: u8 = quoted ? '"' : '>'
	end := include_name_end(source, start, close_char)
	if !include_check_name(pp, start, end, close_char) {
		return {}, true
	}
	return include_make(pp, start, end, quoted), true
}

// include_name_end finds the byte after the closing quote of a header name.
@(private = "file")
include_name_end :: proc(source: string, start: int, close_char: u8) -> int {
	end := start + 1
	for end < len(source) && source[end] != close_char && source[end] != '\n' {
		end += 1
	}
	return end
}

// include_check_name reports a header name that is not closed, or that is empty.
@(private = "file")
include_check_name :: proc(pp: ^Preprocessor, start, end: int, close_char: u8) -> bool {
	source := pp.lexer.source
	if end >= len(source) || source[end] != close_char {
		diag_error(pp.diags, Span{source = pp.lexer.id, start = start, end = end}, "missing terminating %c character in #include", rune(close_char))
		return false
	}
	if end == start + 1 {
		diag_error(pp.diags, Span{source = pp.lexer.id, start = start, end = end + 1}, "empty filename in #include")
		return false
	}
	return true
}

@(private = "file")
include_make :: proc(pp: ^Preprocessor, start, end: int, quoted: bool) -> Include {
	place := Span{source = pp.lexer.id, start = start, end = end + 1}
	return Include{ok = true, name = pp.lexer.source[start + 1:end], quoted = quoted, span = place}
}

// include_from_tokens reads a header name that the line builds out of macros.
@(private = "file")
include_from_tokens :: proc(pp: ^Preprocessor, line: []Token) -> Include {
	tokens := expand_list(pp, line)
	defer delete(tokens)
	if len(tokens) > 0 && tokens[0].kind == .String {
		if include, ok := include_string_name(pp, tokens[0]); ok {
			if len(tokens) > 1 {
				diag_error(pp.diags, tokens[1].span, "extra tokens at the end of the #include directive")
			}
			return include
		}
	}
	if len(tokens) > 0 && tokens[0].kind == .Lt {
		return include_angle_name(pp, tokens[:])
	}
	diag_error(pp.diags, line[0].span, "#include expects \"FILENAME\" or <FILENAME>")
	return {}
}

// include_string_name takes the name out of a string literal token.
@(private = "file")
include_string_name :: proc(pp: ^Preprocessor, token: Token) -> (Include, bool) {
	text := pp_text(pp, token)
	if len(text) < 3 || text[0] != '"' || text[len(text) - 1] != '"' {
		return {}, false
	}
	return Include{ok = true, name = text[1:len(text) - 1], quoted = true, span = pp_location(token)}, true
}

// include_angle_name joins the tokens of a <file> header name.
@(private = "file")
include_angle_name :: proc(pp: ^Preprocessor, tokens: []Token) -> Include {
	b := strings.builder_make(context.temp_allocator)
	for token, i in tokens[1:] {
		if token.kind == .Gt {
			if strings.builder_len(b) == 0 {
				break
			}
			return Include{ok = true, name = strings.to_string(b), quoted = false, span = pp_location(tokens[0])}
		}
		if i > 0 && token.space_before {
			strings.write_byte(&b, ' ')
		}
		strings.write_string(&b, pp_text(pp, token))
	}
	diag_error(pp.diags, pp_location(tokens[0]), "missing '>' in #include")
	return {}
}

// find_include returns the path of the file an #include names. A quoted name is
// looked for next to the including file first. Both forms then go through
// pp.include_dirs in order.
@(private = "file")
find_include :: proc(pp: ^Preprocessor, include: Include) -> (path: string, found: bool) {
	if strings.has_prefix(include.name, "/") {
		return include.name, os.is_file(include.name)
	}
	if include.quoted {
		from := source_path(pp.diags.manager, pp.lexer.id)
		if slash := strings.last_index_byte(from, '/'); slash >= 0 {
			candidate := strings.concatenate({from[:slash + 1], include.name}, context.temp_allocator)
			if os.is_file(candidate) {
				return candidate, true
			}
		} else if os.is_file(include.name) {
			return include.name, true
		}
	}
	for dir in pp.include_dirs {
		candidate := include.name
		if len(dir) > 0 {
			separator := strings.has_suffix(dir, "/") ? "" : "/"
			candidate = strings.concatenate({dir, separator, include.name}, context.temp_allocator)
		}
		if os.is_file(candidate) {
			return candidate, true
		}
	}
	return "", false
}

// do_include starts reading the file of an #include, unless it has nothing to
// add: a #pragma once file seen before, or an include guard that is defined.
@(private = "file")
do_include :: proc(pp: ^Preprocessor, include: Include) {
	id, ok := load_included_file(pp, include)
	if !ok {
		return
	}
	if !include_allowed(pp, include, id) {
		return
	}
	append(&pp.diags.includes, include.span)
	push_file(pp, id)
}

// load_included_file finds the file of an #include and reads it, once.
@(private = "file")
load_included_file :: proc(pp: ^Preprocessor, include: Include) -> (id: SourceId, ok: bool) {
	path, found := find_include(pp, include)
	if !found {
		if builtin, known := include_builtin(pp, include); known {
			return builtin, true
		}
		diag_error(pp.diags, include.span, "'%s' file not found", include.name)
		return NO_SOURCE, false
	}
	absolute := include_absolute_path(path)
	if known, loaded := pp.loaded[absolute]; loaded {
		return known, true
	}
	return include_source(pp, include, path, absolute)
}

// include_builtin reads a header the compiler carries, for an #include that no
// file on the search path has. Its name stands in for its path, so a header
// included twice is read once.
@(private = "file")
include_builtin :: proc(pp: ^Preprocessor, include: Include) -> (id: SourceId, ok: bool) {
	text, known := builtin_header(include.name)
	if !known {
		return NO_SOURCE, false
	}
	key := strings.concatenate({"<", include.name, ">"}, context.temp_allocator)
	if loaded, seen := pp.loaded[key]; seen {
		return loaded, true
	}
	id = source_add(pp.diags.manager, key, text)
	pp.loaded[strings.clone(key)] = id
	return id, true
}

// include_absolute_path returns the absolute path of a file, or the path itself
// when it cannot be made absolute.
@(private = "file")
include_absolute_path :: proc(path: string) -> string {
	absolute, error := os.get_absolute_path(path, context.temp_allocator)
	if error != nil {
		return path
	}
	return absolute
}

// include_source reads a file that was not read before, and remembers it.
@(private = "file")
include_source :: proc(pp: ^Preprocessor, include: Include, path, absolute: string) -> (id: SourceId, ok: bool) {
	loaded_id, load_error := source_load(pp.diags.manager, path)
	if load_error != nil {
		diag_error(pp.diags, include.span, "can't read '%s': %v", path, load_error)
		return NO_SOURCE, false
	}
	pp.loaded[strings.clone(absolute)] = loaded_id
	return loaded_id, true
}

// include_allowed says whether the file still has something to add: a file can
// not include itself, a #pragma once file is read once, and a file whose include
// guard is defined is skipped.
@(private = "file")
include_allowed :: proc(pp: ^Preprocessor, include: Include, id: SourceId) -> bool {
	for file in pp.files {
		if file.lexer.id == id {
			diag_error(pp.diags, include.span, "'%s' includes itself", include.name)
			return false
		}
	}
	if pp.once[id] {
		return false
	}
	if guard, guarded := pp.guards[id]; guarded {
		if _, defined := pp.macros[guard]; defined {
			return false
		}
	}
	return true
}
