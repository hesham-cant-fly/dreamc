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
	if builtin_expand(pp, ex, token) {
		return true
	}
	macro, key, ok := macro_lookup(pp, token)
	if !ok {
		return false
	}
	args: [dynamic]Arg
	defer free_args(&args)
	hide, state := macro_hide(pp, ex, macro, key, token, &args)
	if state != .collected {
		return state == .reported // a bad use goes away, an ordinary name stays
	}
	result: [dynamic]Token
	defer delete(result)
	substitute(pp, macro, macro.body, args[:], &result)
	return expand_result(pp, ex, token, &result, hide)
}

// PredefinedMacro is one of the macros an implementation provides before any
// header is read: the name, and the tokens it stands for, as text.
PredefinedMacro :: struct {
	name: string,
	text: string,
}

// PREDEFINED is what this implementation predefines for the target it compiles for:
// x86-64 Linux, where char is signed, int is 32 bits, long and pointers are 64, and
// the byte is 8 bits. It is the list gcc reports with `gcc -dM -E - < /dev/null` for
// that target, cut down to what a libc header can depend on and this compiler can
// honour. The compiler answers as gcc 11.4.0, the version musl 1.2.6 is tested
// against, and the widths, the limits and the type names are the target's own.
//
// What is deliberately absent, and why:
//
//   __GNUC__ and its family. Defining it changes what musl's own headers do: its
//   errno.h and setjmp.h then take the __attribute__ branches, which this compiler
//   does not parse, and two headers that work today stop working. It goes in when
//   attributes do, not before.
//   __SIZEOF_INT128__ and the __int128 type names, since there is no 128 bit integer
//   type here.
//   The __INT64_C style macros, which are function-like and only a glibc <stdint.h>
//   asks for.
PREDEFINED :: [?]PredefinedMacro {
	{"__x86_64__", "1"},
	{"__x86_64", "1"},
	{"__amd64__", "1"},
	{"__amd64", "1"},
	{"__linux__", "1"},
	{"__linux", "1"},
	{"linux", "1"},
	{"__unix__", "1"},
	{"__unix", "1"},
	{"unix", "1"},
	{"__gnu_linux__", "1"},
	{"__ELF__", "1"},
	{"__LP64__", "1"},
	{"_LP64", "1"},
	{"__ORDER_LITTLE_ENDIAN__", "1234"},
	{"__ORDER_BIG_ENDIAN__", "4321"},
	{"__ORDER_PDP_ENDIAN__", "3412"},
	{"__BYTE_ORDER__", "__ORDER_LITTLE_ENDIAN__"},
	{"__FLOAT_WORD_ORDER__", "__ORDER_LITTLE_ENDIAN__"},
	{"__CHAR_BIT__", "8"},
	{"__SIZEOF_SHORT__", "2"},
	{"__SIZEOF_INT__", "4"},
	{"__SIZEOF_LONG__", "8"},
	{"__SIZEOF_LONG_LONG__", "8"},
	{"__SIZEOF_POINTER__", "8"},
	{"__SIZEOF_FLOAT__", "4"},
	{"__SIZEOF_DOUBLE__", "8"},
	{"__SIZEOF_LONG_DOUBLE__", "16"},
	{"__SIZEOF_SIZE_T__", "8"},
	{"__SIZEOF_PTRDIFF_T__", "8"},
	{"__SIZEOF_WCHAR_T__", "4"},
	{"__SIZEOF_WINT_T__", "4"},
	{"__SIZE_TYPE__", "long unsigned int"},
	{"__PTRDIFF_TYPE__", "long int"},
	{"__WCHAR_TYPE__", "int"},
	{"__WINT_TYPE__", "unsigned int"},
	{"__INTPTR_TYPE__", "long int"},
	{"__UINTPTR_TYPE__", "long unsigned int"},
	{"__INTMAX_TYPE__", "long int"},
	{"__UINTMAX_TYPE__", "long unsigned int"},
	{"__SIG_ATOMIC_TYPE__", "int"},
	{"__INT8_TYPE__", "signed char"},
	{"__INT16_TYPE__", "short int"},
	{"__INT32_TYPE__", "int"},
	{"__INT64_TYPE__", "long int"},
	{"__UINT8_TYPE__", "unsigned char"},
	{"__UINT16_TYPE__", "short unsigned int"},
	{"__UINT32_TYPE__", "unsigned int"},
	{"__UINT64_TYPE__", "long unsigned int"},
	{"__INT_LEAST8_TYPE__", "signed char"},
	{"__INT_LEAST16_TYPE__", "short int"},
	{"__INT_LEAST32_TYPE__", "int"},
	{"__INT_LEAST64_TYPE__", "long int"},
	{"__UINT_LEAST8_TYPE__", "unsigned char"},
	{"__UINT_LEAST16_TYPE__", "short unsigned int"},
	{"__UINT_LEAST32_TYPE__", "unsigned int"},
	{"__UINT_LEAST64_TYPE__", "long unsigned int"},
	{"__INT_FAST8_TYPE__", "signed char"},
	{"__INT_FAST16_TYPE__", "long int"},
	{"__INT_FAST32_TYPE__", "long int"},
	{"__INT_FAST64_TYPE__", "long int"},
	{"__UINT_FAST8_TYPE__", "unsigned char"},
	{"__UINT_FAST16_TYPE__", "long unsigned int"},
	{"__UINT_FAST32_TYPE__", "long unsigned int"},
	{"__UINT_FAST64_TYPE__", "long unsigned int"},
	{"__SCHAR_MAX__", "0x7f"},
	{"__SHRT_MAX__", "0x7fff"},
	{"__INT_MAX__", "0x7fffffff"},
	{"__LONG_MAX__", "0x7fffffffffffffffL"},
	{"__LONG_LONG_MAX__", "0x7fffffffffffffffLL"},
	{"__WCHAR_MAX__", "0x7fffffff"},
	{"__WCHAR_MIN__", "(-__WCHAR_MAX__ - 1)"},
	{"__WINT_MAX__", "0xffffffffU"},
	{"__WINT_MIN__", "0U"},
	{"__PTRDIFF_MAX__", "0x7fffffffffffffffL"},
	{"__SIZE_MAX__", "0xffffffffffffffffUL"},
	{"__INTMAX_MAX__", "0x7fffffffffffffffL"},
	{"__UINTMAX_MAX__", "0xffffffffffffffffUL"},
	{"__INTPTR_MAX__", "0x7fffffffffffffffL"},
	{"__UINTPTR_MAX__", "0xffffffffffffffffUL"},
	{"__SIG_ATOMIC_MAX__", "0x7fffffff"},
	{"__SIG_ATOMIC_MIN__", "(-__SIG_ATOMIC_MAX__ - 1)"},
	{"__INT8_MAX__", "0x7f"},
	{"__INT16_MAX__", "0x7fff"},
	{"__INT32_MAX__", "0x7fffffff"},
	{"__INT64_MAX__", "0x7fffffffffffffffL"},
	{"__UINT8_MAX__", "0xff"},
	{"__UINT16_MAX__", "0xffff"},
	{"__UINT32_MAX__", "0xffffffffU"},
	{"__UINT64_MAX__", "0xffffffffffffffffUL"},
	{"__FLT_RADIX__", "2"},
	{"__FLT_EVAL_METHOD__", "0"},
}

// pp_define_predefined defines the macros every implementation provides and
// that do not change from one place to the next (6.10.8). __FILE__, __LINE__,
// __DATE__ and __TIME__ are made where they are used, by builtin_expand.
pp_define_predefined :: proc(pp: ^Preprocessor) {
	pp_define_builtin(pp, "__STDC__", "1")
	pp_define_builtin(pp, "__STDC_VERSION__", pp.standard == .C11 ? "201112L" : "199901L")
	pp_define_builtin(pp, "__STDC_HOSTED__", "0") // freestanding: there is no library
	for predefined in PREDEFINED {
		pp_define_builtin_tokens(pp, predefined.name, predefined.text)
	}
	if pp.standard == .C11 {
		// The memory orders of <stdatomic.h>, which there is no header to declare.
		pp_define_builtin(pp, "memory_order_relaxed", "0")
		pp_define_builtin(pp, "memory_order_consume", "1")
		pp_define_builtin(pp, "memory_order_acquire", "2")
		pp_define_builtin(pp, "memory_order_release", "3")
		pp_define_builtin(pp, "memory_order_acq_rel", "4")
		pp_define_builtin(pp, "memory_order_seq_cst", "5")
	}
}

// pp_command_line_macros defines and undefines what -D and -U asked for, in the
// order they were given, as if the file began with those #define and #undef lines
// (6.10.8).
pp_command_line_macros :: proc(pp: ^Preprocessor, macros: []MacroOption) {
	for macro in macros {
		if macro.undefine {
			key := pool_intern_string(pp.pool, macro.name)
			macro_forget(pp, key)
			delete_key(&pp.macros, key)
			continue
		}
		pp_define_builtin_tokens(pp, macro.name, macro.value)
	}
}

// macro_forget puts away what a macro of this name holds. A macro that is defined
// again, by a -D that names a predefined macro or by a second #define, replaces the
// entry, and the tokens of the body it replaces belong to nobody else.
@(private = "file")
macro_forget :: proc(pp: ^Preprocessor, key: StringId) {
	if old, exists := pp.macros[key]; exists {
		delete(old.body)
		delete(old.params)
	}
}

// pp_define_builtin_tokens defines an object-like macro whose body is every token
// of the text, which is what a predefined macro needs when it stands for more than
// one token, as __SIZE_TYPE__ does.
@(private = "file")
pp_define_builtin_tokens :: proc(pp: ^Preprocessor, name, text: string) {
	body := lex_scratch_all(pp, text)
	if body == nil {
		return
	}
	key := pool_intern_string(pp.pool, name)
	macro_forget(pp, key)
	pp.macros[key] = Macro{name = key, body = body}
}

// pp_define_builtin defines an object-like macro whose body is one token.
@(private = "file")
pp_define_builtin :: proc(pp: ^Preprocessor, name, text: string) {
	token, ok := lex_scratch(pp, text)
	if !ok {
		return
	}
	key := pool_intern_string(pp.pool, name)
	body := make([]Token, 1)
	body[0] = token
	body[0].space_before = false
	body[0].at_line_start = false
	body[0].hide = 0
	macro_forget(pp, key)
	pp.macros[key] = Macro{name = key, body = body}
}

// builtin_expand pushes the expansion of one of the macros that are made where
// they are used: __FILE__, __LINE__, __DATE__ and __TIME__ (6.10.8). It says
// whether the token was one of them.
@(private = "file")
builtin_expand :: proc(pp: ^Preprocessor, ex: ^Expander, token: Token) -> bool {
	if token.kind != .Identifier {
		return false
	}
	name := pp_text(pp, token)
	if len(name) < 7 || name[0] != '_' || name[1] != '_' {
		return false
	}
	text: string
	switch name {
	case "__FILE__":
		text = fmt.tprintf("\"%s\"", source_path(pp.diags.manager, pp_location(token).source))
	case "__LINE__":
		text = fmt.tprintf("%d", span_start_line(pp.diags.manager, pp_location(token)))
	case "__DATE__":
		text = fmt.tprintf("\"%s\"", pp.date)
	case "__TIME__":
		text = fmt.tprintf("\"%s\"", pp.clock)
	case:
		return false
	}
	expanded, ok := lex_scratch(pp, text)
	if !ok {
		return false
	}
	expanded.expanded = true
	expanded.use = token.expanded ? token.use : token.span
	expanded.space_before = false
	expanded.at_line_start = false
	one := [1]Token{expanded}
	ex_push_list(ex, one[:])
	return true
}

// UseState says how a use of a function-like macro ended.
@(private = "file")
UseState :: enum {
	not_a_use, // no ( followed, so the name is an ordinary identifier
	reported,  // the arguments were wrong, and the error is reported
	collected, // the arguments were read
}

// macro_lookup finds the macro the token names, when it may be expanded here.
@(private = "file")
macro_lookup :: proc(pp: ^Preprocessor, token: Token) -> (macro: Macro, key: StringId, ok: bool) {
	if len(pp.macros) == 0 {
		return {}, 0, false
	}
	key, ok = ident_key(pp, token)
	if !ok {
		return {}, 0, false
	}
	entry, found := pp.macros[key]
	if !found || hide_has(pp, token.hide, key) {
		return {}, 0, false
	}
	return entry, key, true
}

// macro_hide works out the hide set for a use of the macro and, for a
// function-like macro, reads its arguments.
@(private = "file")
macro_hide :: proc(pp: ^Preprocessor, ex: ^Expander, macro: Macro, key: StringId, token: Token, args: ^[dynamic]Arg) -> (hide: u32, state: UseState) {
	if !macro.function {
		return hide_add(pp, token.hide, key), .collected
	}
	open, have := ex_next(pp, ex)
	if !have || open.kind != .LParen {
		if have {
			append(&ex.stack, open)
		}
		return 0, .not_a_use
	}
	rparen, collected := collect_args(pp, ex, macro, token, args)
	if !collected {
		return 0, .reported
	}
	return hide_add(pp, hide_intersect(pp, token.hide, rparen.hide), key), .collected
}

// expand_result marks the expansion as coming from this use, drops the
// placemarkers, and hands it to the expander.
@(private = "file")
expand_result :: proc(pp: ^Preprocessor, ex: ^Expander, token: Token, result: ^[dynamic]Token, hide: u32) -> bool {
	mark_expansion(pp, token, result, hide)
	ex.pend_line ||= token.at_line_start
	ex.pend_space ||= token.space_before
	if len(result) > 0 {
		result[0].space_before = false
		ex_push_list(ex, result[:])
	}
	return true
}

@(private = "file")
mark_expansion :: proc(pp: ^Preprocessor, token: Token, result: ^[dynamic]Token, hide: u32) {
	use := token.expanded ? token.use : token.span
	kept := 0
	for item in result {
		if item.kind != PLACEMARKER {
			result[kept] = expansion_token(pp, item, use, hide)
			kept += 1
		}
	}
	resize(result, kept)
}

// expansion_token returns one token of an expansion, marked with this use's hide
// set and source.
@(private = "file")
expansion_token :: proc(pp: ^Preprocessor, item: Token, use: Span, hide: u32) -> Token {
	item := item
	item.hide = hide_union(pp, item.hide, hide)
	item.expanded = true
	item.use = use
	item.at_line_start = false
	return item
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
	rparen, ok = collect_arg_tokens(pp, ex, macro, name, args)
	if !ok {
		return {}, false
	}
	if !check_arg_count(pp, macro, name, args) {
		return {}, false
	}
	return rparen, true
}

// collect_arg_tokens reads tokens into arguments up to the ) that closes the
// list, and stops at the end of the source.
@(private = "file")
collect_arg_tokens :: proc(pp: ^Preprocessor, ex: ^Expander, macro: Macro, name: Token, args: ^[dynamic]Arg) -> (rparen: Token, ok: bool) {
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
		if token.kind == .RParen && depth == 0 {
			append(args, current)
			return token, true
		}
		if token.kind == .Comma && depth == 0 && (!macro.variadic || len(args) < fixed) {
			append(args, current)
			current = {}
			continue
		}
		depth = step_depth(depth, token.kind)
		append(&current.raw, arg_token(token))
	}
}

// step_depth follows the nesting of parentheses inside an argument.
@(private = "file")
step_depth :: proc(depth: int, kind: TokenKind) -> int {
	#partial switch kind {
	case .LParen:
		return depth + 1
	case .RParen:
		return depth - 1
	}
	return depth
}

// arg_token clears the line-start flag of a token that goes into an argument.
@(private = "file")
arg_token :: proc(token: Token) -> Token {
	token := token
	if token.at_line_start {
		token.at_line_start = false
		token.space_before = true
	}
	return token
}

// check_arg_count reports arguments that do not match the parameters, and fills
// in the empty list of variable arguments.
@(private = "file")
check_arg_count :: proc(pp: ^Preprocessor, macro: Macro, name: Token, args: ^[dynamic]Arg) -> bool {
	given := len(args)
	name_text := pp_text(pp, name)
	if len(macro.params) == 0 && given == 1 && len(args[0].raw) == 0 {
		given = 0 // F() of a macro with no parameters
		free_args(args)
		args^ = {}
	}
	if macro.variadic {
		return check_variadic_count(pp, macro, name, name_text, given, args)
	}
	return check_fixed_count(pp, macro, name, name_text, given)
}

@(private = "file")
check_variadic_count :: proc(pp: ^Preprocessor, macro: Macro, name: Token, name_text: string, given: int, args: ^[dynamic]Arg) -> bool {
	fixed := len(macro.params) - 1
	if given < fixed {
		diag_error(pp.diags, pp_location(name), "macro \"%s\" requires %d arguments, but only %d given", name_text, fixed, given)
		return false
	}
	if given == fixed {
		append(args, Arg{}) // the variable arguments are left out
	}
	return true
}

@(private = "file")
check_fixed_count :: proc(pp: ^Preprocessor, macro: Macro, name: Token, name_text: string, given: int) -> bool {
	if given == len(macro.params) {
		return true
	}
	if given < len(macro.params) {
		diag_error(pp.diags, pp_location(name), "macro \"%s\" requires %d arguments, but only %d given", name_text, len(macro.params), given)
		return false
	}
	diag_error(pp.diags, pp_location(name), "macro \"%s\" passed %d arguments, but takes just %d", name_text, given, len(macro.params))
	return false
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
		next, handled := substitute_step(pp, macro, seq, i, args, out, &scratch)
		if !handled {
			append(out, seq[i])
			next = i + 1
		}
		i = next
	}
}

// substitute_step handles one token of a replacement list, and reports where the
// next token is and whether it handled this one.
@(private = "file")
substitute_step :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, out: ^[dynamic]Token, scratch: ^[dynamic]Token) -> (next: int, handled: bool) {
	token := seq[i]
	if token.kind == .HashHash && i > 0 && i + 1 < len(seq) {
		return paste_step(pp, macro, seq, i, args, out, scratch), true
	}
	if !macro.function {
		return 0, false
	}
	next, handled = substitute_operator(pp, macro, seq, i, args, out)
	if handled {
		return next, true
	}
	if p := param_index(pp, macro, token); p >= 0 {
		return param_step(pp, macro, seq, i, args, out, scratch), true
	}
	return 0, false
}

// substitute_operator handles the # and __VA_OPT__ operators of a macro body.
@(private = "file")
substitute_operator :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, out: ^[dynamic]Token) -> (next: int, handled: bool) {
	token := seq[i]
	if token.kind == .Hash && i + 1 < len(seq) {
		if p := param_index(pp, macro, seq[i + 1]); p >= 0 {
			append(out, stringify(pp, args[p].raw[:], token))
			return i + 2, true
		}
	}
	if token.kind == .HashHashHash && i + 1 < len(seq) {
		if p := param_index(pp, macro, seq[i + 1]); p >= 0 {
			append(out, treat_identifier(pp, args[p].raw[:], token));
			return i + 2, true
		}
	}
	if macro.variadic && is_named(pp, token, "__VA_OPT__") {
		return va_opt_step(pp, macro, seq, i, args, out), true
	}
	return 0, false
}

// paste_step does a ##: it pastes the last token written with the next operand.
@(private = "file")
paste_step :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, out: ^[dynamic]Token, scratch: ^[dynamic]Token) -> int {
	if len(out) == 0 {
		append(out, Token{kind = PLACEMARKER, span = seq[i].span})
	}
	right, next := operand(pp, macro, seq, i + 1, args, scratch)
	left := pop(out)
	joined, ok := paste(pp, left, right[0])
	if ok {
		append(out, joined)
	} else {
		append(out, left, right[0])
	}
	append(out, ..right[1:])
	return next
}

@(private = "file")
va_opt_step :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, out: ^[dynamic]Token) -> int {
	end := va_opt_end(seq, i)
	assert(end > 0)
	before := len(out)
	va_opt(pp, macro, seq[i + 2:end], args, out)
	if len(out) == before {
		append(out, Token{kind = PLACEMARKER, span = seq[i].span})
	}
	return end + 1
}

// param_step replaces a parameter with its argument. A ## after the parameter
// wants the argument as it was written.
@(private = "file")
param_step :: proc(pp: ^Preprocessor, macro: Macro, seq: []Token, i: int, args: []Arg, out: ^[dynamic]Token, scratch: ^[dynamic]Token) -> int {
	token := seq[i]
	p := param_index(pp, macro, token)
	if i + 1 < len(seq) && seq[i + 1].kind == .HashHash {
		right, _ := operand(pp, macro, seq, i, args, scratch)
		append(out, ..right)
		return i + 1
	}
	before := len(out)
	append(out, ..arg_expanded(pp, &args[p]))
	if len(out) > before {
		out[before].space_before = token.space_before
	}
	return i + 1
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

@(private = "file")
treat_identifier :: proc(pp: ^Preprocessor, tokens: []Token, hash: Token) -> Token {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)

	for token, i in tokens {
		if i > 0 && token.space_before {
			strings.write_byte(&b, ' ');
		}
		text := pp_text(pp, token)
		strings.write_string(&b, text)
	}

	text := strings.to_string(b)
	id := source_add(pp.diags.manager, "<macro>", text)
	name := pool_intern_string(pp.pool, text)
	return Token {
		kind = .Identifier,
		name = name,
		span = {
			source = id,
			start = 0,
			end = len(text),
		},
		space_before = hash.space_before,
		at_line_start= false,
	}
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

// lex_scratch_all lexes the text of a predefined macro into the tokens its body is
// made of, and returns nil when the text holds no token.
lex_scratch_all :: proc(pp: ^Preprocessor, text: string) -> []Token {
	id := source_add(pp.diags.manager, "<macro>", text)
	lexer: Lexer
	lexer_init(&lexer, pp.diags, id, pp.pool)
	lexer.abort_at_eof = false
	lexer.line_only = true
	pp.diags.suppress += 1
	defer pp.diags.suppress -= 1
	body := make([dynamic]Token)
	for {
		token := lexer_next(&lexer)
		if token.kind == .Eof || token.kind == .LineEnd {
			break
		}
		token.at_line_start = false
		token.hide = 0
		append(&body, token)
	}
	if len(body) == 0 {
		delete(body)
		return nil
	}
	body[0].space_before = false
	return body[:]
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
	if !check_glue_ends(pp, macro.body) {
		return false
	}
	for token, i in macro.body {
		if !check_macro_token(pp, macro, token, i) {
			return false
		}
	}
	return true
}

// check_glue_ends reports a ## at either end of a replacement list.
@(private = "file")
check_glue_ends :: proc(pp: ^Preprocessor, body: []Token) -> bool {
	if len(body) == 0 {
		return true
	}
	if body[0].kind != .HashHash && body[len(body) - 1].kind != .HashHash {
		return true
	}
	bad := body[0].kind == .HashHash ? body[0] : body[len(body) - 1]
	diag_error(pp.diags, bad.span, "'##' cannot appear at either end of a macro expansion")
	return false
}

// check_macro_token reports one token of a replacement list that may not be
// there.
@(private = "file")
check_macro_token :: proc(pp: ^Preprocessor, macro: Macro, token: Token, i: int) -> bool {
	if macro.function && token.kind == .Hash && !check_hash_operand(pp, macro, token, i) {
		return false
	}
	if token.kind != .Identifier {
		return true
	}
	text := pp_text(pp, token)
	if text == "__VA_ARGS__" {
		return check_va_args(pp, macro, token)
	}
	if text == "__VA_OPT__" {
		return check_va_opt(pp, macro, token, i)
	}
	return true
}

// check_hash_operand reports a # that no parameter follows.
@(private = "file")
check_hash_operand :: proc(pp: ^Preprocessor, macro: Macro, token: Token, i: int) -> bool {
	body := macro.body
	if i + 1 < len(body) && param_index(pp, macro, body[i + 1]) >= 0 {
		return true
	}
	diag_error(pp.diags, token.span, "'#' is not followed by a macro parameter")
	return false
}

@(private = "file")
check_va_args :: proc(pp: ^Preprocessor, macro: Macro, token: Token) -> bool {
	if macro.variadic {
		return true
	}
	diag_error(pp.diags, token.span, "__VA_ARGS__ can only appear in the expansion of a variadic macro")
	return false
}

@(private = "file")
check_va_opt :: proc(pp: ^Preprocessor, macro: Macro, token: Token, i: int) -> bool {
	if !macro.variadic {
		diag_error(pp.diags, token.span, "__VA_OPT__ can only appear in the expansion of a variadic macro")
		return false
	}
	if i + 1 >= len(macro.body) || macro.body[i + 1].kind != .LParen {
		diag_error(pp.diags, token.span, "__VA_OPT__ must be followed by an opening parenthesis")
		return false
	}
	if va_opt_end(macro.body, i) < 0 {
		diag_error(pp.diags, token.span, "unterminated __VA_OPT__")
		return false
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
