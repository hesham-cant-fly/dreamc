package main

import "core:os"
import "core:strings"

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
// There is no built-in search path. Not done yet: function-like macros, # and
// ##, predefined macros.
//
// Directives are read line by line straight from the lexer, which is told not
// to scan ahead (fill_limit is 1), so the lexer never scans text before the
// preprocessor knows whether it is skipped. Text in a skipped group is scanned
// quietly: stray quotes in prose are not errors there.

PP_BUFFER_SIZE :: 64

Macro :: struct {
	name: StringId,
	body: []Token, // owned by the macro
	span: Span, // the name in the #define
}

// Cond is one open #if group.
Cond :: struct {
	span:          Span, // the #if, #ifdef or #ifndef
	parent_active: bool, // the group around this one is being read
	taking:        bool, // the current branch is being read
	taken:         bool, // a branch was already read (or the group is skipped)
	seen_else:     bool,
}

// Frame is a macro expansion that is being read. The tokens of a macro body are
// handed out one by one so nothing is copied. A frame with macro NULL_STRING
// holds plain tokens (the line of an #if).
Frame :: struct {
	macro:    StringId,
	tokens:   []Token,
	pos:      int,
	use:      Span,
	is_macro: bool,
}

// IncludeFile is a file being read: the main file, or one that an #include
// opened. The lexer is stored here, not on the heap. The lexer of the innermost
// file is pp.lexer.
IncludeFile :: struct {
	lexer:       Lexer,
	cond_base:   int, // len(pp.conds) when the file was entered
	// Detection of the include guard idiom, a file that is nothing but
	// #ifndef X ... #endif. 0: nothing seen yet, 1: inside the guard, 2: the
	// guard closed at the end of the file, 3: not a guard.
	guard_state: int,
	guard:       StringId,
	guard_depth: int, // len(pp.conds) inside the guard
}

MAX_INCLUDE_DEPTH :: 200

Preprocessor :: struct {
	diags:              ^Diagnostics,
	pool:               ^Pool,
	lexer:              ^Lexer, // of the file being read
	main:               SourceId,
	files:              [dynamic]IncludeFile,
	// The -I directories, searched in order. Set it after pp_init.
	include_dirs:       []string,
	loaded:             map[string]SourceId, // absolute path to the file, so a file is read once
	once:               map[SourceId]bool, // files with #pragma once
	guards:             map[SourceId]StringId, // files wrapped in an include guard, and its macro
	macros:             map[StringId]Macro,
	conds:              [dynamic]Cond,
	frames:             [dynamic]Frame,
	line:               [dynamic]Token, // scratch for the rest of a directive line
	// Line break and spacing of macro uses that expanded to nothing, handed to
	// the next token so the output keeps its shape.
	pending_line_start: bool,
	pending_space:      bool,
	buffer:             [PP_BUFFER_SIZE]Token,
	head:               int,
	count:              int,
	done:               bool,
}

// pp_init preprocesses the file `id` of diags.manager. Names go into pool,
// which must outlive the tokens.
pp_init :: proc(pp: ^Preprocessor, diags: ^Diagnostics, id: SourceId, pool: ^Pool) {
	pp^ = {}
	pp.diags = diags
	pp.pool = pool
	pp.main = id
	reserve(&pp.files, MAX_INCLUDE_DEPTH)
	push_file(pp, id)
	if absolute, error := os.get_absolute_path(source_path(diags.manager, id), context.temp_allocator); error == nil {
		pp.loaded[strings.clone(absolute)] = id
	}
}

// push_file starts reading the file `id`.
@(private = "file")
push_file :: proc(pp: ^Preprocessor, id: SourceId) {
	// pp.files never grows past its capacity (pp_init reserves it and do_include
	// stops at MAX_INCLUDE_DEPTH), so it is never reallocated and pp.lexer and
	// the pointers into it stay valid while files are pushed.
	assert(len(pp.files) < cap(pp.files))
	append(&pp.files, IncludeFile{cond_base = len(pp.conds)})
	lexer := &pp.files[len(pp.files) - 1].lexer
	lexer_init(lexer, pp.diags, id, pp.pool)
	lexer.fill_limit = 1
	lexer.abort_at_eof = false
	lexer.line_only = true
	pp.lexer = lexer
}

pp_destroy :: proc(pp: ^Preprocessor) {
	for _, macro in pp.macros {
		delete(macro.body)
	}
	delete(pp.macros)
	delete(pp.files)
	for path in pp.loaded {
		delete(path)
	}
	delete(pp.loaded)
	delete(pp.once)
	delete(pp.guards)
	delete(pp.conds)
	delete(pp.frames)
	delete(pp.line)
	pp^ = {}
}

// pp_text returns the source text of a token. For a token from a macro
// expansion that is the spelling in the macro body.
pp_text :: proc(pp: ^Preprocessor, token: Token) -> string {
	return span_string(pp.diags.manager, token.span)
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
		if token, ok := next_from_frames(pp, 0); ok {
			return pp_emit(pp, token)
		}
		skipping := pp_skipping(pp)
		pp.lexer.quiet = skipping
		token := lexer_next(pp.lexer)
		if token.kind == .Eof {
			file := &pp.files[len(pp.files) - 1]
			for cond in pp.conds[file.cond_base:] {
				diag_error(pp.diags, cond.span, "unterminated conditional directive")
			}
			resize(&pp.conds, file.cond_base)
			if len(pp.files) == 1 {
				return token
			}
			if file.guard_state == 2 {
				pp.guards[file.lexer.id] = file.guard
			}
			pop(&pp.files)
			if len(pp.diags.includes) > 0 {
				pop(&pp.diags.includes)
			}
			pp.lexer = &pp.files[len(pp.files) - 1].lexer
			continue
		}
		if token.kind == .LineEnd {
			continue
		}
		if token.kind == .Hash && token.at_line_start {
			handle_directive(pp, token)
			continue
		}
		if file := &pp.files[len(pp.files) - 1]; file.guard_state == 0 {
			file.guard_state = 3 // text before the guard
		}
		if skipping {
			continue
		}
		if try_expand(pp, token) {
			continue
		}
		return pp_emit(pp, token)
	}
}

// pp_emit hands the spacing of expanded-away macro uses to the next token.
@(private = "file")
pp_emit :: proc(pp: ^Preprocessor, token: Token) -> Token {
	token := token
	if pp.pending_line_start {
		token.at_line_start = true
		pp.pending_line_start = false
	}
	if pp.pending_space {
		token.space_before = true
		pp.pending_space = false
	}
	return token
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

// try_expand pushes the expansion of the token when it names a macro that is
// not already being expanded. An empty expansion leaves its spacing behind.
try_expand :: proc(pp: ^Preprocessor, token: Token) -> bool {
	if len(pp.macros) == 0 {
		return false
	}
	key, ok := ident_key(pp, token)
	if !ok {
		return false
	}
	macro, found := pp.macros[key]
	if !found {
		return false
	}
	for frame in pp.frames {
		if frame.is_macro && frame.macro == key {
			return false
		}
	}
	pp.pending_line_start ||= token.at_line_start
	pp.pending_space ||= token.space_before
	if len(macro.body) > 0 {
		use := token.expanded ? token.use : token.span
		append(&pp.frames, Frame{macro = key, tokens = macro.body, use = use, is_macro = true})
	}
	return true
}

// next_from_frames returns the next token of the expansions above `floor`,
// expanding nested macro names, or false when they are used up.
next_from_frames :: proc(pp: ^Preprocessor, floor: int) -> (Token, bool) {
	for len(pp.frames) > floor {
		frame := &pp.frames[len(pp.frames) - 1]
		if frame.pos >= len(frame.tokens) {
			pop(&pp.frames)
			continue
		}
		token := frame.tokens[frame.pos]
		if frame.is_macro {
			token.expanded = true
			token.use = frame.use
			token.at_line_start = false
			if frame.pos == 0 {
				token.space_before = false
			}
		}
		frame.pos += 1
		if try_expand(pp, token) {
			continue
		}
		return token, true
	}
	return {}, false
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
	skipping := pp_skipping(pp)
	name_token := lexer_next(pp.lexer)
	name := pp_text(pp, name_token)
	span := span_join(hash.span, name_token.span)
	file := &pp.files[len(pp.files) - 1]
	if file.guard_state == 0 && name != "ifndef" {
		file.guard_state = 3
	}
	include: Include

	switch name {
	case "if":
		if skipping {
			skip_line_rest(pp)
			push_cond(pp, span, false)
		} else {
			push_cond(pp, span, eval_if(pp, span))
		}
	case "ifdef", "ifndef":
		value := false
		guard := NULL_STRING
		if skipping {
			skip_line_rest(pp)
		} else if lexer_line_ends(pp.lexer) {
			diag_error(pp.diags, span, "macro name missing after #%s", name)
		} else {
			token := lexer_next(pp.lexer)
			if key, ok := ident_key(pp, token); ok {
				_, defined := pp.macros[key]
				value = name == "ifdef" ? defined : !defined
				guard = key
			} else {
				diag_error(pp.diags, token.span, "macro name must be an identifier")
			}
			warn_extra(pp, name, true)
		}
		push_cond(pp, span, value)
		if file.guard_state == 0 {
			if guard != NULL_STRING && len(pp.conds) == file.cond_base + 1 {
				file.guard_state = 1
				file.guard = guard
				file.guard_depth = len(pp.conds)
			} else {
				file.guard_state = 3
			}
		}
	case "elif":
		if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
			diag_error(pp.diags, span, "#elif without #if")
			break
		}
		index := len(pp.conds) - 1
		if file.guard_state == 1 && len(pp.conds) == file.guard_depth {
			file.guard_state = 3
		}
		if pp.conds[index].seen_else {
			diag_error(pp.diags, span, "#elif after #else")
			pp.conds[index].taking = false
		} else if !pp.conds[index].parent_active || pp.conds[index].taken {
			pp.conds[index].taking = false
		} else {
			value := eval_if(pp, span)
			pp.conds[index].taking = value
			pp.conds[index].taken = value
		}
	case "else":
		if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
			diag_error(pp.diags, span, "#else without #if")
			break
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
	case "endif":
		if len(pp.conds) <= file.cond_base { // a file can not close the groups of its includer
			diag_error(pp.diags, span, "#endif without #if")
			break
		}
		warn_extra(pp, name, pp.conds[len(pp.conds) - 1].parent_active)
		pop(&pp.conds)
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
			diag_warning(pp.diags, span, "#line is not supported yet and is ignored")
		}
	case "pragma":
		// Only "once" means something so far, the rest is ignored.
		if !skipping && !lexer_line_ends(pp.lexer) {
			if token := lexer_next(pp.lexer); pp_text(pp, token) == "once" {
				pp.once[file.lexer.id] = true
			}
		}
	case "error", "warning":
		if !skipping {
			message := strings.trim_space(rest_of_line_text(pp, name_token.span.end))
			skip_line_rest(pp)
			if name == "error" {
				diag_error(pp.diags, span, "#error %s", message)
			} else {
				diag_warning(pp.diags, span, "#warning %s", message)
			}
		}
	case:
		if !skipping {
			diag_error(pp.diags, name_token.span, "invalid preprocessing directive #%s", name)
		}
	}
	skip_line_rest(pp)
	if file.guard_state == 1 && len(pp.conds) < file.guard_depth {
		// The #endif of the guard. It is a guard when nothing follows it.
		lexer_line_ends(&file.lexer)
		file.guard_state = file.lexer.pos >= len(file.lexer.source) ? 2 : 3
	}
	if include.ok {
		do_include(pp, include)
	}
}

@(private = "file")
push_cond :: proc(pp: ^Preprocessor, span: Span, value: bool) {
	parent := !pp_skipping(pp)
	append(&pp.conds, Cond{span = span, parent_active = parent, taking = parent && value, taken = value || !parent})
}

@(private = "file")
directive_define :: proc(pp: ^Preprocessor, span: Span) {
	if lexer_line_ends(pp.lexer) {
		diag_error(pp.diags, span, "macro name missing")
		return
	}
	name_token := lexer_next(pp.lexer)
	key, ok := ident_key(pp, name_token)
	if !ok {
		diag_error(pp.diags, name_token.span, "macro name must be an identifier")
		return
	}
	if pp_text(pp, name_token) == "defined" {
		diag_error(pp.diags, name_token.span, "\"defined\" cannot be used as a macro name")
		return
	}
	rest := collect_line(pp)
	if len(rest) > 0 && rest[0].kind == .LParen && !rest[0].space_before {
		diag_error(pp.diags, name_token.span, "function-like macros are not implemented yet")
		return
	}
	body := make([]Token, len(rest))
	for token, i in rest {
		body[i] = token
		body[i].at_line_start = false
	}
	if len(body) > 0 {
		body[0].space_before = false
	}
	if old, exists := pp.macros[key]; exists {
		if !same_body(pp, old.body, body) {
			diag_warning(pp.diags, name_token.span, "'%s' redefined", pp_text(pp, name_token))
		}
		delete(old.body)
	}
	pp.macros[key] = Macro{name = key, body = body, span = name_token.span}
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
	source := pp.lexer.source
	start := name_token.span.end
	for start < len(source) && (source[start] == ' ' || source[start] == '\t') {
		start += 1
	}
	if start < len(source) && (source[start] == '"' || source[start] == '<') {
		quoted := source[start] == '"'
		close_char: u8 = quoted ? '"' : '>'
		end := start + 1
		for end < len(source) && source[end] != close_char && source[end] != '\n' {
			end += 1
		}
		place := Span{source = pp.lexer.id, start = start, end = min(end + 1, len(source))}
		if end >= len(source) || source[end] != close_char {
			diag_error(pp.diags, Span{source = pp.lexer.id, start = start, end = end}, "missing terminating %c character in #include", rune(close_char))
			return {}
		}
		if end == start + 1 {
			diag_error(pp.diags, place, "empty filename in #include")
			return {}
		}
		return Include{ok = true, name = source[start + 1:end], quoted = quoted, span = place}
	}

	line := collect_line(pp)
	if len(line) == 0 {
		diag_error(pp.diags, span, "#include expects \"FILENAME\" or <FILENAME>")
		return {}
	}
	// Expand the macros of the line.
	tokens := make([dynamic]Token, context.temp_allocator)
	saved_line_start, saved_space := pp.pending_line_start, pp.pending_space
	for token in line {
		floor := len(pp.frames)
		if try_expand(pp, token) {
			for {
				expanded, ok := next_from_frames(pp, floor)
				if !ok {
					break
				}
				append(&tokens, expanded)
			}
		} else {
			append(&tokens, token)
		}
	}
	pp.pending_line_start, pp.pending_space = saved_line_start, saved_space

	first := line[0]
	if len(tokens) > 0 && tokens[0].kind == .String {
		text := pp_text(pp, tokens[0])
		if len(text) >= 3 && text[0] == '"' && text[len(text) - 1] == '"' {
			return Include{ok = true, name = text[1:len(text) - 1], quoted = true, span = pp_location(tokens[0])}
		}
	}
	if len(tokens) > 0 && tokens[0].kind == .Lt {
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
	diag_error(pp.diags, first.span, "#include expects \"FILENAME\" or <FILENAME>")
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
	path, found := find_include(pp, include)
	if !found {
		diag_error(pp.diags, include.span, "'%s' file not found", include.name)
		return
	}
	if len(pp.files) >= MAX_INCLUDE_DEPTH {
		diag_error(pp.diags, include.span, "#include nested too deeply (limit %d)", MAX_INCLUDE_DEPTH)
		return
	}
	absolute, abs_error := os.get_absolute_path(path, context.temp_allocator)
	if abs_error != nil {
		absolute = path
	}
	id, known := pp.loaded[absolute]
	if !known {
		loaded_id, load_error := source_load(pp.diags.manager, path)
		if load_error != nil {
			diag_error(pp.diags, include.span, "can't read '%s': %v", path, load_error)
			return
		}
		id = loaded_id
		pp.loaded[strings.clone(absolute)] = id
	}
	if pp.once[id] {
		return
	}
	if guard, guarded := pp.guards[id]; guarded {
		if _, defined := pp.macros[guard]; defined {
			return
		}
	}
	append(&pp.diags.includes, include.span)
	push_file(pp, id)
}
