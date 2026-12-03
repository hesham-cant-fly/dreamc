package main

import "core:strings"

// C11 lexer over a byte string (ISO/IEC 9899:2011 6.4).
//
// The lexer owns a ring buffer of LEXER_BUFFER_SIZE tokens. When the buffer is
// empty it scans ahead until the buffer is full (or the source ends), then
// stops. The consumer drains it with lexer_next and lexer_peek, and the next
// refill happens only once the buffer is empty again (lexer_peek tops it up
// when the lookahead it was asked for is not buffered yet).
//
// Tokens carry only a kind and a span. Whitespace and comments are skipped.
// Anything that is not a valid token (stray byte, unterminated string, char
// constant or block comment) is reported through the Diagnostics right away and
// skipped, so one run finds every lexical error in the file. When the end of
// the source is reached with errors, the lexer panics (see
// diag_abort_if_errors). Preprocessing is not done here: # and ## are plain
// punctuators.

LEXER_BUFFER_SIZE :: 64

Lexer :: struct {
	diags:  ^Diagnostics,
	source: string,
	id:     SourceId, // file the text came from, put into every Span
	pos:    int,
	done:   bool, // the Eof token has been scanned into the buffer
	buffer: [LEXER_BUFFER_SIZE]Token,
	head:   int, // index of the oldest buffered token
	count:  int, // number of buffered tokens
}

// lexer_init lexes the file `id` of diags.manager.
lexer_init :: proc(lexer: ^Lexer, diags: ^Diagnostics, id: SourceId) {
	lexer^ = {}
	lexer.diags = diags
	lexer.source = source_text(diags.manager, id)
	lexer.id = id
}

// lexer_text returns the source text of a token.
lexer_text :: proc(lexer: ^Lexer, token: Token) -> string {
	return lexer.source[token.span.start:token.span.end]
}

// lexer_peek returns the token `ahead` places in front of the next one without
// consuming it. ahead must be below LEXER_BUFFER_SIZE. Past the end it returns
// Eof.
lexer_peek :: proc(lexer: ^Lexer, ahead := 0) -> Token {
	assert(ahead >= 0 && ahead < LEXER_BUFFER_SIZE)
	if lexer.count <= ahead {
		lexer_fill(lexer)
	}
	if ahead >= lexer.count {
		return lexer_eof_token(lexer)
	}
	return lexer.buffer[(lexer.head + ahead) % LEXER_BUFFER_SIZE]
}

// lexer_next consumes and returns the next token. Once the source is used up it
// keeps returning Eof.
lexer_next :: proc(lexer: ^Lexer) -> Token {
	if lexer.count == 0 {
		lexer_fill(lexer)
	}
	if lexer.count == 0 {
		return lexer_eof_token(lexer)
	}
	token := lexer.buffer[lexer.head]
	lexer.head = (lexer.head + 1) % LEXER_BUFFER_SIZE
	lexer.count -= 1
	return token
}

// lexer_ended reports whether every token has been consumed, that is, whether
// the next token is Eof. It may scan ahead to find out.
lexer_ended :: proc(lexer: ^Lexer) -> bool {
	return lexer_peek(lexer).kind == .Eof
}

// lexer_fill scans tokens into the buffer until it is full or Eof was scanned.
lexer_fill :: proc(lexer: ^Lexer) {
	for lexer.count < LEXER_BUFFER_SIZE && !lexer.done {
		token := lexer_scan(lexer)
		lexer.buffer[(lexer.head + lexer.count) % LEXER_BUFFER_SIZE] = token
		lexer.count += 1
		if token.kind == .Eof {
			lexer.done = true
			diag_abort_if_errors(lexer.diags)
		}
	}
}

@(private = "file")
lexer_eof_token :: proc(lexer: ^Lexer) -> Token {
	end := len(lexer.source)
	return Token{kind = .Eof, span = Span{source = lexer.id, start = end, end = end}}
}

@(private = "file")
Punctuator :: struct {
	spelling: string,
	kind:     TokenKind,
}

// Longest spellings first, so the first prefix match is the longest match.
// Digraphs (6.4.6) map to the kind of the token they stand for.
@(private = "file")
PUNCTUATORS :: [?]Punctuator {
	{"%:%:", .HashHash},
	{"...", .Ellipsis},
	{"<<=", .ShlAssign},
	{">>=", .ShrAssign},
	{"->", .Arrow},
	{"++", .PlusPlus},
	{"--", .MinusMinus},
	{"<<", .Shl},
	{">>", .Shr},
	{"<=", .Le},
	{">=", .Ge},
	{"==", .EqEq},
	{"!=", .NotEq},
	{"&&", .AmpAmp},
	{"||", .PipePipe},
	{"*=", .StarAssign},
	{"/=", .SlashAssign},
	{"%=", .PercentAssign},
	{"+=", .PlusAssign},
	{"-=", .MinusAssign},
	{"&=", .AmpAssign},
	{"^=", .CaretAssign},
	{"|=", .PipeAssign},
	{"##", .HashHash},
	{"<:", .LBracket},
	{":>", .RBracket},
	{"<%", .LBrace},
	{"%>", .RBrace},
	{"%:", .Hash},
	{"[", .LBracket},
	{"]", .RBracket},
	{"(", .LParen},
	{")", .RParen},
	{"{", .LBrace},
	{"}", .RBrace},
	{".", .Dot},
	{"&", .Amp},
	{"*", .Star},
	{"+", .Plus},
	{"-", .Minus},
	{"~", .Tilde},
	{"!", .Bang},
	{"/", .Slash},
	{"%", .Percent},
	{"<", .Lt},
	{">", .Gt},
	{"^", .Caret},
	{"|", .Pipe},
	{"?", .Question},
	{":", .Colon},
	{";", .Semicolon},
	{"=", .Assign},
	{",", .Comma},
	{"#", .Hash},
}

@(private = "file")
is_digit :: proc(c: u8) -> bool {
	return c >= '0' && c <= '9'
}

@(private = "file")
is_ident_start :: proc(c: u8) -> bool {
	// Bytes >= 0x80 are UTF-8 sequences (universal character names in source).
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$' || c >= 0x80
}

@(private = "file")
is_ident_char :: proc(c: u8) -> bool {
	return is_ident_start(c) || is_digit(c)
}

@(private = "file")
at :: proc(lexer: ^Lexer, offset := 0) -> u8 {
	index := lexer.pos + offset
	if index >= len(lexer.source) {
		return 0
	}
	return lexer.source[index]
}

@(private = "file")
make_token :: proc(lexer: ^Lexer, kind: TokenKind, start, end: int) -> Token {
	return Token{kind = kind, span = Span{source = lexer.id, start = start, end = end}}
}

// skip_trivia skips whitespace, comments and line continuations. It returns -1,
// or the start of a block comment that is never closed (the lexer then sits at
// the end of the source).
@(private = "file")
skip_trivia :: proc(lexer: ^Lexer) -> int {
	for lexer.pos < len(lexer.source) {
		c := at(lexer)
		switch {
		case c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f':
			lexer.pos += 1
		case c == '\\' && at(lexer, 1) == '\n':
			lexer.pos += 2
		case c == '\\' && at(lexer, 1) == '\r' && at(lexer, 2) == '\n':
			lexer.pos += 3
		case c == '/' && at(lexer, 1) == '/':
			// A backslash-newline continues the comment onto the next line.
			for lexer.pos < len(lexer.source) && at(lexer) != '\n' {
				if at(lexer) == '\\' && at(lexer, 1) == '\n' {
					lexer.pos += 2
				} else if at(lexer) == '\\' && at(lexer, 1) == '\r' && at(lexer, 2) == '\n' {
					lexer.pos += 3
				} else {
					lexer.pos += 1
				}
			}
		case c == '/' && at(lexer, 1) == '*':
			start := lexer.pos
			lexer.pos += 2
			closed := false
			for lexer.pos < len(lexer.source) {
				if at(lexer) == '*' && at(lexer, 1) == '/' {
					lexer.pos += 2
					closed = true
					break
				}
				lexer.pos += 1
			}
			if !closed {
				return start
			}
		case:
			return -1
		}
	}
	return -1
}

// string_prefix_length returns the length of an encoding prefix (L, u, U, u8)
// when it is directly followed by a quote, and -1 otherwise.
@(private = "file")
string_prefix_length :: proc(lexer: ^Lexer) -> int {
	prefix := 0
	switch at(lexer) {
	case 'L', 'U':
		prefix = 1
	case 'u':
		prefix = at(lexer, 1) == '8' ? 2 : 1
	}
	quote := at(lexer, prefix)
	if quote == '"' || quote == '\'' {
		return prefix
	}
	return -1
}

// scan_quoted scans a string literal or character constant. On an error it
// reports it, skips what it scanned and returns false.
@(private = "file")
scan_quoted :: proc(lexer: ^Lexer, start, prefix: int) -> (Token, bool) {
	quote := at(lexer, prefix)
	what := quote == '"' ? "string literal" : "character constant"
	lexer.pos += prefix + 1
	content := lexer.pos
	for {
		if lexer.pos >= len(lexer.source) || at(lexer) == '\n' {
			span := Span{source = lexer.id, start = start, end = lexer.pos}
			diag_error(lexer.diags, span, "unterminated %s", what)
			return {}, false
		}
		c := at(lexer)
		if c == '\\' && lexer.pos + 1 < len(lexer.source) {
			lexer.pos += 2
		} else if c == quote {
			lexer.pos += 1
			break
		} else {
			lexer.pos += 1
		}
	}
	if quote == '\'' && lexer.pos - 1 == content {
		span := Span{source = lexer.id, start = start, end = lexer.pos}
		diag_error(lexer.diags, span, "empty character constant")
		return {}, false
	}
	return make_token(lexer, quote == '"' ? .String : .Char, start, lexer.pos), true
}

// scan_number scans a preprocessing number (6.4.8) and classifies it as Integer
// or Float. It does not check that the digits are valid for the suffix or base.
@(private = "file")
scan_number :: proc(lexer: ^Lexer) -> Token {
	start := lexer.pos
	is_hex := at(lexer) == '0' && (at(lexer, 1) == 'x' || at(lexer, 1) == 'X')
	is_float := false
	for lexer.pos < len(lexer.source) {
		c := at(lexer)
		exponent := is_hex ? (c == 'p' || c == 'P') : (c == 'e' || c == 'E')
		if (c == 'e' || c == 'E' || c == 'p' || c == 'P') && (at(lexer, 1) == '+' || at(lexer, 1) == '-') {
			if exponent {
				is_float = true
			}
			lexer.pos += 2
		} else if c == '.' {
			is_float = true
			lexer.pos += 1
		} else if is_ident_char(c) {
			if exponent {
				is_float = true
			}
			lexer.pos += 1
		} else {
			break
		}
	}
	return make_token(lexer, is_float ? .Float : .Integer, start, lexer.pos)
}

@(private = "file")
lexer_scan :: proc(lexer: ^Lexer) -> Token {
	for {
		unterminated := skip_trivia(lexer)
		if unterminated >= 0 {
			span := Span{source = lexer.id, start = unterminated, end = lexer.pos}
			diag_error(lexer.diags, span, "unterminated block comment")
		}
		start := lexer.pos
		if start >= len(lexer.source) {
			return make_token(lexer, .Eof, start, start)
		}

		c := at(lexer)
		if prefix := string_prefix_length(lexer); prefix >= 0 || c == '"' || c == '\'' {
			if token, ok := scan_quoted(lexer, start, max(prefix, 0)); ok {
				return token
			}
			continue
		}
		if is_ident_start(c) {
			for is_ident_char(at(lexer)) {
				lexer.pos += 1
			}
			text := lexer.source[start:lexer.pos]
			return make_token(lexer, token_keyword(text), start, lexer.pos)
		}
		if is_digit(c) || (c == '.' && is_digit(at(lexer, 1))) {
			return scan_number(lexer)
		}

		rest := lexer.source[start:]
		for punctuator in PUNCTUATORS {
			if strings.has_prefix(rest, punctuator.spelling) {
				lexer.pos += len(punctuator.spelling)
				return make_token(lexer, punctuator.kind, start, lexer.pos)
			}
		}

		lexer.pos += 1
		span := Span{source = lexer.id, start = start, end = lexer.pos}
		diag_error(lexer.diags, span, "unexpected character %q", rune(c))
	}
}
