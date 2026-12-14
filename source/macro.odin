package main

import "core:fmt"
import "core:mem"
import "core:strings"

// Macro expansion (C11 6.10.3), for object-like and function-like macros.
//
// The algorithm is the one of Dave Prosser, the one the standard describes in
// words. Every token has a hide set, the names of the macros it came out of,
// and a macro name is not expanded when it is in its own hide set. That is what
// stops a macro from being expanded inside its own expansion, and it also
// decides the hard cases right (a name that was not expanded stays that way
// even when it is rescanned together with a ( that follows it).
//
// A macro use is expanded when the name is read from an Expander: the
// arguments are read, each one is expanded on its own when its parameter is
// used without # or ##, the body is built (# makes a string, ## pastes two
// tokens), and the result is pushed back to be read, and rescanned, together
// with the rest of the source.

// ex_push_list makes the tokens the next ones of the expander, in order.
ex_push_list :: proc(ex: ^Expander, tokens: []Token) {
	#reverse for token in tokens {
		append(&ex.stack, token)
	}
}

// ex_next returns the next token of the expander. It is false at the end of an
// expander that does not read the source files.
ex_next :: proc(pp: ^Preprocessor, ex: ^Expander) -> (Token, bool) {
	if len(ex.stack) > 0 {
		return pop(&ex.stack), true
	}
	if ex.from_files {
		return lex_token(pp), true
	}
	return {}, false
}

// ex_take_pending gives the spacing of expanded-away macro uses to a token.
ex_take_pending :: proc(ex: ^Expander, token: Token) -> Token {
	token := token
	if ex.pend_line {
		token.at_line_start = true
		ex.pend_line = false
	}
	if ex.pend_space {
		token.space_before = true
		ex.pend_space = false
	}
	return token
}

// expand_list returns the tokens with every macro in them expanded, as if they
// were all of the source. A function-like macro name at the end is left alone.
expand_list :: proc(pp: ^Preprocessor, tokens: []Token) -> [dynamic]Token {
	ex: Expander
	defer delete(ex.stack)
	ex_push_list(&ex, tokens)
	out: [dynamic]Token
	for {
		token, more := ex_next(pp, &ex)
		if !more {
			break
		}
		if expand_one(pp, &ex, token) {
			continue
		}
		append(&out, ex_take_pending(&ex, token))
	}
	return out
}

// expand_one pushes the expansion of the token to the expander when it is the
// name of a macro that may be expanded, and says whether it did. A function-like
// macro name that no ( follows is not a use. An empty expansion leaves its
// spacing behind.
expand_one :: proc(pp: ^Preprocessor, ex: ^Expander, token: Token) -> bool {
	if len(pp.macros) == 0 {
		return false
	}
	key, ok := ident_key(pp, token)
	if !ok {
		return false
	}
	macro, found := pp.macros[key]
	if !found || hide_has(pp, token.hide, key) {
		return false
	}

	args: [dynamic]Arg
	defer free_args(&args)
	hide: u32
	if macro.function {
		open, have := ex_next(pp, ex)
		if !have || open.kind != .LParen {
			if have {
				append(&ex.stack, open)
			}
			return false
		}
		rparen, collected := collect_args(pp, ex, macro, token, &args)
		if !collected {
			return true // reported, and the use goes away
		}
		hide = hide_add(pp, hide_intersect(pp, token.hide, rparen.hide), key)
	} else {
		hide = hide_add(pp, token.hide, key)
	}

	result: [dynamic]Token
	defer delete(result)
	substitute(pp, macro, macro.body, args[:], &result)

	use := token.expanded ? token.use : token.span
	kept := 0
	for item in result {
		if item.kind == PLACEMARKER {
			continue
		}
		item := item
		item.hide = hide_union(pp, item.hide, hide)
		item.expanded = true
		item.use = use
		item.at_line_start = false
		result[kept] = item
		kept += 1
	}
	resize(&result, kept)

	ex.pend_line ||= token.at_line_start
	ex.pend_space ||= token.space_before
	if len(result) > 0 {
		result[0].space_before = false
		ex_push_list(ex, result[:])
	}
	return true
}

@(private = "file")
free_args :: proc(args: ^[dynamic]Arg) {
	for arg in args {
		delete(arg.raw)
		delete(arg.expanded)
	}
	delete(args^)
}

// collect_args reads the arguments of a use of the function-like macro, after
// its (, up to the matching ). It returns that ) and false when the arguments
// are wrong (the error is reported).
@(private = "file")
collect_args :: proc(pp: ^Preprocessor, ex: ^Expander, macro: Macro, name: Token, args: ^[dynamic]Arg) -> (rparen: Token, ok: bool) {
	fixed := macro.variadic ? len(macro.params) - 1 : len(macro.params)
	current: Arg
	depth := 0
	for {
		token, more := ex_next(pp, ex)
		if !more || token.kind == .Eof {
			if more {
				append(&ex.stack, token) // the end is still there for the reader
			}
			diag_error(pp.diags, pp_location(name), "unterminated argument list invoking macro \"%s\"", pp_text(pp, name))
			delete(current.raw)
			return {}, false
		}
		if token.kind == .LParen {
			depth += 1
		} else if token.kind == .RParen {
			if depth == 0 {
				rparen = token
				break
			}
			depth -= 1
		} else if token.kind == .Comma && depth == 0 && (!macro.variadic || len(args) < fixed) {
			append(args, current)
			current = {}
			continue
		}
		if token.at_line_start {
			token.at_line_start = false
			token.space_before = true
		}
		append(&current.raw, token)
	}
	append(args, current)

	given := len(args)
	name_text := pp_text(pp, name)
	if len(macro.params) == 0 && given == 1 && len(args[0].raw) == 0 {
		given = 0 // F() of a macro with no parameters
		free_args(args)
		args^ = {}
	}
	if macro.variadic {
		if given < fixed {
			diag_error(pp.diags, pp_location(name), "macro \"%s\" requires %d arguments, but only %d given", name_text, fixed, given)
			return {}, false
		}
		if given == fixed {
			append(args, Arg{}) // the variable arguments are left out
		}
	} else if given != len(macro.params) {
		if given < len(macro.params) {
			diag_error(pp.diags, pp_location(name), "macro \"%s\" requires %d arguments, but only %d given", name_text, len(macro.params), given)
		} else {
			diag_error(pp.diags, pp_location(name), "macro \"%s\" passed %d arguments, but takes just %d", name_text, given, len(macro.params))
		}
		return {}, false
	}
	return rparen, true
}

// arg_expanded returns the argument with its macros expanded, made once.
@(private = "file")
arg_expanded :: proc(pp: ^Preprocessor, arg: ^Arg) -> []Token {
	if !arg.done {
		arg.expanded = expand_list(pp, arg.raw[:])
		arg.done = true
	}
	return arg.expanded[:]
}

// param_index returns which parameter of the macro the token names, or -1.
@(private = "file")
param_index :: proc(pp: ^Preprocessor, macro: Macro, token: Token) -> int {
	if !macro.function {
		return -1
	}
	key, ok := ident_key(pp, token)
	if !ok {
		return -1
	}
	for param, i in macro.params {
		if param == key {
			return i
		}
	}
	return -1
}

@(private = "file")
is_named :: proc(pp: ^Preprocessor, token: Token, name: string) -> bool {
	return token.kind == .Identifier && pp_text(pp, token) == name
}

// va_opt_end returns the index of the ) that closes the __VA_OPT__( at seq[i],
// or -1.
@(private = "file")
va_opt_end :: proc(seq: []Token, i: int) -> int {
	if i + 1 >= len(seq) || seq[i + 1].kind != .LParen {
		return -1
	}
	depth := 0
	for j in i + 1 ..< len(seq) {
		#partial switch seq[j].kind {
		case .LParen:
			depth += 1
		case .RParen:
			depth -= 1
			if depth == 0 {
				return j
			}
		}
	}
	return -1
}

// operand returns the tokens that stand for seq[i] as an operand of ##: the
// unexpanded argument of a parameter, the content of a __VA_OPT__, or the token.
// An empty operand is one placemarker. `next` is the index after the operand.
// The tokens are in `scratch` or in seq or in an argument.
@(private = "file")
operand :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, scratch: ^[dynamic]Token) -> (tokens: []Token, next: int) {
	token := seq[i]
	clear(scratch)
	if p := param_index(pp, macro, token); p >= 0 {
		raw := args[p].raw[:]
		if len(raw) == 0 {
			append(scratch, Token{kind = PLACEMARKER, span = token.span})
			return scratch[:], i + 1
		}
		append(scratch, ..raw)
		scratch[0].space_before = token.space_before
		return scratch[:], i + 1
	}
	if macro.variadic && is_named(pp, token, "__VA_OPT__") {
		end := va_opt_end(seq, i)
		assert(end > 0) // checked when the macro was defined
		va_opt(pp, macro, seq[i + 2:end], args, scratch)
		if len(scratch) == 0 {
			append(scratch, Token{kind = PLACEMARKER, span = token.span})
		}
		return scratch[:], end + 1
	}
	append(scratch, token)
	return scratch[:], i + 1
}

// va_opt appends the content of a __VA_OPT__ when there are variable arguments.
@(private = "file")
va_opt :: proc(pp: ^Preprocessor, macro: Macro, content: []Token, args: []Arg, out: ^[dynamic]Token) {
	if len(arg_expanded(pp, &args[len(args) - 1])) > 0 {
		substitute(pp, macro, content, args, out)
	}
}

// substitute appends the replacement of seq, a macro body or a part of it, to
// out: parameters replaced, # and ## done. Placemarkers are left in.
@(private = "file")
substitute :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, args: []Arg, out: ^[dynamic]Token) {
	scratch: [dynamic]Token
	defer delete(scratch)
	i := 0
	for i < len(seq) {
		token := seq[i]
		if token.kind == .HashHash && i > 0 && i + 1 < len(seq) {
			if len(out) == 0 {
				append(out, Token{kind = PLACEMARKER, span = token.span})
			}
			right, next := operand(pp, macro, seq, i + 1, args, &scratch)
			left := pop(out)
			joined, ok := paste(pp, left, right[0])
			if ok {
				append(out, joined)
			} else {
				append(out, left, right[0])
			}
			append(out, ..right[1:])
			i = next
			continue
		}
		if macro.function {
			if token.kind == .Hash && i + 1 < len(seq) {
				if p := param_index(pp, macro, seq[i + 1]); p >= 0 {
					append(out, stringify(pp, args[p].raw[:], token))
					i += 2
					continue
				}
			}
			if macro.variadic && is_named(pp, token, "__VA_OPT__") {
				end := va_opt_end(seq, i)
				assert(end > 0)
				before := len(out)
				va_opt(pp, macro, seq[i + 2:end], args, out)
				if len(out) == before {
					append(out, Token{kind = PLACEMARKER, span = token.span})
				}
				i = end + 1
				continue
			}
			if p := param_index(pp, macro, token); p >= 0 {
				if i + 1 < len(seq) && seq[i + 1].kind == .HashHash {
					right, _ := operand(pp, macro, seq, i, args, &scratch)
					append(out, ..right)
				} else {
					before := len(out)
					append(out, ..arg_expanded(pp, &args[p]))
					if len(out) > before {
						out[before].space_before = token.space_before
					}
				}
				i += 1
				continue
			}
		}
		append(out, token)
		i += 1
	}
}

// stringify makes the string literal of the # operator: the spelling of the
// tokens, a single space where there was white space, and a backslash before
// each " and \ in a string or character constant.
@(private = "file")
stringify :: proc(pp: ^Preprocessor, tokens: []Token, hash: Token) -> Token {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_byte(&b, '"')
	for token, i in tokens {
		if i > 0 && token.space_before {
			strings.write_byte(&b, ' ')
		}
		text := pp_text(pp, token)
		if token.kind == .String || token.kind == .Char {
			for c in transmute([]u8)text {
				if c == '"' || c == '\\' {
					strings.write_byte(&b, '\\')
				}
				strings.write_byte(&b, c)
			}
		} else {
			strings.write_string(&b, text)
		}
	}
	strings.write_byte(&b, '"')
	result, ok := lex_scratch(pp, strings.to_string(b))
	if !ok {
		diag_error(pp.diags, pp_location(hash), "invalid string literal made by the # operator")
		return Token{kind = PLACEMARKER, span = hash.span}
	}
	result.space_before = hash.space_before
	return result
}

// paste joins two tokens for the ## operator. It is false (and reports an error)
// when the text is not one token.
@(private = "file")
paste :: proc(pp: ^Preprocessor, left, right: Token) -> (Token, bool) {
	if left.kind == PLACEMARKER {
		return right, true
	}
	if right.kind == PLACEMARKER {
		return left, true
	}
	left_text, right_text := pp_text(pp, left), pp_text(pp, right)
	text := strings.concatenate({left_text, right_text})
	defer delete(text)
	result, ok := lex_scratch(pp, text)
	if !ok {
		diag_error(pp.diags, pp_location(left), "pasting \"%s\" and \"%s\" does not give a valid preprocessing token", left_text, right_text)
		return {}, false
	}
	result.space_before = left.space_before
	result.hide = hide_intersect(pp, left.hide, right.hide)
	return result, true
}

// lex_scratch reads the text as exactly one token. The text becomes a source
// file of its own, so the token has a span like any other.
@(private = "file")
lex_scratch :: proc(pp: ^Preprocessor, text: string) -> (Token, bool) {
	id := source_add(pp.diags.manager, "<macro>", text)
	lexer: Lexer
	lexer_init(&lexer, pp.diags, id, pp.pool)
	lexer.abort_at_eof = false
	lexer.line_only = true
	pp.diags.suppress += 1
	token := lexer_next(&lexer)
	after := lexer_next(&lexer)
	pp.diags.suppress -= 1
	if token.kind == .Eof || token.kind == .LineEnd || after.kind != .Eof || token.span.start != 0 || token.span.end != len(text) {
		return {}, false
	}
	token.at_line_start = false
	token.space_before = false
	return token, true
}

// ---------------------------------------------------------------------------
// Defining macros.

// parse_macro_params reads the parameter list of a function-like #define. line
// starts with the (. It returns the parameters and the index of the first token
// of the body.
// MacroParams is the state of reading a parameter list: the names so far, where
// the parser is, and whether the last one is the variadic one.
MacroParams :: struct {
	list:     [dynamic]StringId,
	index:    int,
	variadic: bool,
}

parse_macro_params :: proc(pp: ^Preprocessor, line: []Token, variadic: ^bool) -> (params: []StringId, end: int, ok: bool) {
	state := MacroParams{list = make([dynamic]StringId), index = 1}
	if state.index < len(line) && line[state.index].kind == .RParen {
		delete(state.list)
		return nil, state.index + 1, true
	}
	done := false
	for !done {
		if !macro_param_step(pp, line, &state, &done) {
			delete(state.list)
			return nil, 0, false
		}
	}
	variadic^ = state.variadic
	return state.list[:], state.index + 1, true
}

// macro_param_step reads one parameter, and the ',' or ')' after it.
macro_param_step :: proc(pp: ^Preprocessor, line: []Token, state: ^MacroParams, done: ^bool) -> bool {
	if state.index >= len(line) {
		diag_error(pp.diags, line[len(line) - 1].span, "missing ')' in macro parameter list")
		return false
	}
	token := line[state.index]
	if token.kind == .Ellipsis {
		state.variadic = true
		append(&state.list, pool_intern_string(pp.pool, "__VA_ARGS__"))
		state.index += 1
		done^ = true
		return true
	}
	if !macro_param_name(pp, line, state) {
		return false
	}
	return macro_param_separator(pp, line, state, done)
}

// macro_param_name reads one parameter name, which may be followed by "..." as
// GNU C allows.
macro_param_name :: proc(pp: ^Preprocessor, line: []Token, state: ^MacroParams) -> bool {
	token := line[state.index]
	if !is_identifier_like(token) {
		diag_error(pp.diags, token.span, "expected a parameter name, found \"%s\"", pp_text(pp, token))
		return false
	}
	key, _ := ident_key(pp, token)
	va_args := pool_intern_string(pp.pool, "__VA_ARGS__")
	if key == va_args {
		diag_error(pp.diags, token.span, "__VA_ARGS__ can not be used as a parameter name")
		return false
	}
	for other in state.list {
		if other == key {
			diag_error(pp.diags, token.span, "duplicate macro parameter \"%s\"", pp_text(pp, token))
			return false
		}
	}
	append(&state.list, key)
	state.index += 1
	if state.index < len(line) && line[state.index].kind == .Ellipsis { // name... (GNU)
		state.variadic = true
		state.index += 1
		state.list[len(state.list) - 1] = key
		return true
	}
	return true
}

// macro_param_separator reads what follows a parameter: a ',', a ')', or the
// end of a GNU variadic parameter.
macro_param_separator :: proc(pp: ^Preprocessor, line: []Token, state: ^MacroParams, done: ^bool) -> bool {
	if state.variadic && state.index < len(line) && line[state.index].kind == .RParen {
		done^ = true
		return true
	}
	if state.index >= len(line) {
		diag_error(pp.diags, line[state.index - 1].span, "missing ')' in macro parameter list")
		return false
	}
	if line[state.index].kind == .Comma {
		state.index += 1
		return true
	}
	if line[state.index].kind == .RParen {
		done^ = true
		return true
	}
	diag_error(pp.diags, line[state.index].span, "expected ',' or ')' in the macro parameter list, found \"%s\"", pp_text(pp, line[state.index]))
	return false
}

// check_macro_body reports what can not be in a replacement list.
check_macro_body :: proc(pp: ^Preprocessor, macro: Macro) -> bool {
	body := macro.body
	if len(body) > 0 {
		if body[0].kind == .HashHash || body[len(body) - 1].kind == .HashHash {
			bad := body[0].kind == .HashHash ? body[0] : body[len(body) - 1]
			diag_error(pp.diags, bad.span, "'##' cannot appear at either end of a macro expansion")
			return false
		}
	}
	for token, i in body {
		if macro.function && token.kind == .Hash {
			if i + 1 >= len(body) || param_index(pp, macro, body[i + 1]) < 0 {
				diag_error(pp.diags, token.span, "'#' is not followed by a macro parameter")
				return false
			}
		}
		if token.kind != .Identifier {
			continue
		}
		text := pp_text(pp, token)
		if text == "__VA_ARGS__" && !macro.variadic {
			diag_error(pp.diags, token.span, "__VA_ARGS__ can only appear in the expansion of a variadic macro")
			return false
		}
		if text == "__VA_OPT__" {
			if !macro.variadic {
				diag_error(pp.diags, token.span, "__VA_OPT__ can only appear in the expansion of a variadic macro")
				return false
			}
			if i + 1 >= len(body) || body[i + 1].kind != .LParen {
				diag_error(pp.diags, token.span, "__VA_OPT__ must be followed by an opening parenthesis")
				return false
			}
			if va_opt_end(body, i) < 0 {
				diag_error(pp.diags, token.span, "unterminated __VA_OPT__")
				return false
			}
		}
	}
	return true
}

// ---------------------------------------------------------------------------
// Hide sets: sorted lists of macro names, shared by index.

@(private = "file")
hide_intern :: proc(pp: ^Preprocessor, ids: []StringId) -> u32 {
	if len(ids) == 0 {
		return 0
	}
	if id, found := pp.hide_index[string(mem.slice_to_bytes(ids))]; found {
		return id
	}
	stored := make([]StringId, len(ids))
	copy(stored, ids)
	id := u32(len(pp.hide_sets))
	append(&pp.hide_sets, stored)
	pp.hide_index[string(mem.slice_to_bytes(stored))] = id
	return id
}

@(private = "file")
hide_has :: proc(pp: ^Preprocessor, set: u32, name: StringId) -> bool {
	for member in pp.hide_sets[set] {
		if member == name {
			return true
		}
	}
	return false
}

@(private = "file")
hide_add :: proc(pp: ^Preprocessor, set: u32, name: StringId) -> u32 {
	if hide_has(pp, set, name) {
		return set
	}
	return hide_union(pp, set, hide_intern(pp, {name}))
}

@(private = "file")
hide_union :: proc(pp: ^Preprocessor, a, b: u32) -> u32 {
	if a == b || b == 0 {
		return a
	}
	if a == 0 {
		return b
	}
	x, y := pp.hide_sets[a], pp.hide_sets[b]
	merged := make([dynamic]StringId, 0, len(x) + len(y))
	defer delete(merged)
	i, j := 0, 0
	for i < len(x) || j < len(y) {
		if j >= len(y) || (i < len(x) && x[i] < y[j]) {
			append(&merged, x[i])
			i += 1
		} else if i >= len(x) || y[j] < x[i] {
			append(&merged, y[j])
			j += 1
		} else {
			append(&merged, x[i])
			i += 1
			j += 1
		}
	}
	return hide_intern(pp, merged[:])
}

@(private = "file")
hide_intersect :: proc(pp: ^Preprocessor, a, b: u32) -> u32 {
	if a == b {
		return a
	}
	if a == 0 || b == 0 {
		return 0
	}
	x, y := pp.hide_sets[a], pp.hide_sets[b]
	common := make([dynamic]StringId, 0, min(len(x), len(y)))
	defer delete(common)
	i, j := 0, 0
	for i < len(x) && j < len(y) {
		if x[i] < y[j] {
			i += 1
		} else if y[j] < x[i] {
			j += 1
		} else {
			append(&common, x[i])
			i += 1
			j += 1
		}
	}
	return hide_intern(pp, common[:])
}
