package main

import "core:strings"
import "core:unicode/utf8"

// C11 lexer over a byte string (ISO/IEC 9899:2011 6.4).
//
// The lexer owns a ring buffer of LEXER_BUFFER_SIZE tokens. When the buffer is
// empty it scans ahead until the buffer is full (or the source ends), then
// stops. The consumer drains it with lexer_next and lexer_peek, and the next
// refill happens only once the buffer is empty again (lexer_peek tops it up
// when the lookahead it was asked for is not buffered yet).
//
// Tokens carry a kind and a span, plus an interned name (identifiers, strings)
// or a value (character constants). Whitespace and comments are skipped.
// Anything that is not a valid token (stray byte, unterminated string, char
// constant or block comment) is reported through the Diagnostics right away and
// skipped, so one run finds every lexical error in the file. When the end of
// the source is reached with errors, the lexer panics (see
// diag_abort_if_errors). Preprocessing is not done here: # and ## are plain
// punctuators.

LEXER_BUFFER_SIZE :: 64

Lexer :: struct {
	diags:  ^Diagnostics,
	pool:   ^Pool, // identifier names and string values are interned here
	source: string,
	id:     SourceId, // file the text came from, put into every Span
	pos:    int,
	done:   bool, // the Eof token has been scanned into the buffer
	buffer: [LEXER_BUFFER_SIZE]Token,
	head:   int, // index of the oldest buffered token
	count:  int, // number of buffered tokens
	// How many tokens lexer_fill may buffer. The preprocessor sets it to 1 so
	// that nothing is scanned before it knows how to treat it.
	fill_limit:     int,
	// Report the Eof summary (diag_abort_if_errors). The preprocessor does it
	// itself, after its own errors.
	abort_at_eof:   bool,
	// Drop every diagnostic while scanning (text in a skipped #if group).
	quiet:          bool,
	// Never read past the end of a line while recovering from an error: return
	// a LineEnd token instead, so that a # on the next line is still seen.
	line_only:      bool,
	// Trivia seen since the last token: a line break, any whitespace or comment.
	newline:        bool,
	space:          bool,
}

// lexer_init lexes the file `id` of diags.manager. Names and string values go
// into pool, which must outlive the tokens.
lexer_init :: proc(lexer: ^Lexer, diags: ^Diagnostics, id: SourceId, pool: ^Pool) {
	assert(pool != nil)
	lexer^ = {}
	lexer.diags = diags
	lexer.pool = pool
	lexer.source = source_text(diags.manager, id)
	lexer.id = id
	lexer.fill_limit = LEXER_BUFFER_SIZE
	lexer.abort_at_eof = true
	lexer.newline = true // the start of the file is the start of a line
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
	for lexer.count < lexer.fill_limit && !lexer.done {
		token := lexer_scan(lexer)
		lexer.buffer[(lexer.head + lexer.count) % LEXER_BUFFER_SIZE] = token
		lexer.count += 1
		if token.kind == .Eof {
			lexer.done = true
			if lexer.abort_at_eof {
				diag_abort_if_errors(lexer.diags)
			}
		}
	}
}

@(private = "file")
lexer_eof_token :: proc(lexer: ^Lexer) -> Token {
	end := len(lexer.source)
	return Token{kind = .Eof, span = Span{source = lexer.id, start = end, end = end}, name = NULL_STRING, at_line_start = true}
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
	return Token{kind = kind, span = Span{source = lexer.id, start = start, end = end}, name = NULL_STRING}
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
			lexer.space = true
			if c == '\n' {
				lexer.newline = true
			}
			lexer.pos += 1
		case c == '\\' && at(lexer, 1) == '\n':
			lexer.pos += 2
		case c == '\\' && at(lexer, 1) == '\r' && at(lexer, 2) == '\n':
			lexer.pos += 3
		case c == '/' && at(lexer, 1) == '/':
			lexer.space = true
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
			lexer.space = true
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

// scan_quoted scans a string literal or character constant, checking its escape
// sequences (6.4.4.4, 6.4.5). Every error found is reported. When there was one,
// nothing is returned (false) and lexing goes on after the literal. A character
// constant with more than one character is only a warning: its value is
// implementation-defined, and the token is still returned.
@(private = "file")
scan_quoted :: proc(lexer: ^Lexer, start, prefix: int) -> (Token, bool) {
	quote := at(lexer, prefix)
	what := quote == '"' ? "string literal" : "character constant"
	lexer.pos += prefix + 1
	valid := true
	characters := 0
	for {
		if lexer.pos >= len(lexer.source) || at(lexer) == '\n' {
			span := Span{source = lexer.id, start = start, end = lexer.pos}
			diag_error(lexer.diags, span, "unterminated %s", what)
			return {}, false
		}
		c := at(lexer)
		if c == '\\' {
			if at(lexer, 1) == '\n' {
				lexer.pos += 2 // line splice, not a character
			} else if at(lexer, 1) == '\r' && at(lexer, 2) == '\n' {
				lexer.pos += 3
			} else {
				if !scan_escape(lexer) {
					valid = false
				}
				characters += 1
			}
		} else if c == quote {
			lexer.pos += 1
			break
		} else {
			_, size := utf8.decode_rune_in_string(lexer.source[lexer.pos:])
			lexer.pos += max(size, 1)
			characters += 1
		}
	}
	span := Span{source = lexer.id, start = start, end = lexer.pos}
	if quote == '\'' && valid {
		if characters == 0 {
			diag_error(lexer.diags, span, "empty character constant")
			return {}, false
		}
		if characters > 1 {
			diag_warning(lexer.diags, span, "multi-character character constant")
		}
	}
	if !valid {
		return {}, false
	}
	token := make_token(lexer, quote == '"' ? .String : .Char, start, lexer.pos)
	elements := make([dynamic]Element)
	defer delete(elements)
	literal_elements(lexer.source[start + prefix + 1:lexer.pos - 1], &elements)
	kind := literal_kind(lexer.source[start:start + prefix])
	if quote == '"' {
		token.name = pool_intern_string(lexer.pool, string_value(elements[:], kind))
	} else {
		token.value = char_value(elements[:], kind)
	}
	return token, true
}

// The characters of a string literal or character constant, after escapes.
// An element is a code point, or for \x and octal escapes a raw code unit.
@(private = "file")
Element :: struct {
	value: u32,
	raw:   bool,
}

// What a literal's encoding prefix means for its elements: bytes (none, u8),
// 16-bit units (u) or 32-bit units (U, L).
@(private = "file")
LiteralKind :: enum {
	Narrow,
	Utf8,
	Char16,
	Char32,
	Wide,
}

@(private = "file")
literal_kind :: proc(prefix: string) -> LiteralKind {
	switch prefix {
	case "u8":
		return .Utf8
	case "u":
		return .Char16
	case "U":
		return .Char32
	case "L":
		return .Wide
	}
	return .Narrow
}

// literal_elements splits the text between the quotes into elements. The text
// has been checked by scan_quoted, so every escape in it is valid.
@(private = "file")
literal_elements :: proc(body: string, elements: ^[dynamic]Element) {
	for i := 0; i < len(body); {
		if body[i] != '\\' {
			i += literal_plain_element(body[i:], elements)
			continue
		}
		i += literal_escape_element(body[i:], elements)
	}
}

// literal_plain_element adds one character that is not an escape, and returns
// how many bytes of the body it took.
@(private = "file")
literal_plain_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	value, size := utf8.decode_rune_in_string(body)
	if value == utf8.RUNE_ERROR && size <= 1 {
		append(elements, Element{u32(body[0]), true})
		return 1
	}
	append(elements, Element{u32(value), false})
	return size
}

// literal_escape_element adds the element of one escape sequence, and returns
// how many bytes of the body it took.
@(private = "file")
literal_escape_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	next := body[1]
	if next == '\n' {
		return 2 // line splice
	}
	if next == '\r' {
		return 3
	}
	// The backslash itself, then whatever the escape took.
	return 1 + escape_element(body, elements)
}

// escape_element adds the element of the character after a backslash, and
// returns how many bytes of the body it took after the backslash.
@(private = "file")
escape_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	next := body[1]
	switch next {
	case 'a':
		append(elements, Element{7, false})
	case 'b':
		append(elements, Element{8, false})
	case 'f':
		append(elements, Element{12, false})
	case 'n':
		append(elements, Element{10, false})
	case 'r':
		append(elements, Element{13, false})
	case 't':
		append(elements, Element{9, false})
	case 'v':
		append(elements, Element{11, false})
	case '0' ..= '7':
		return octal_element(body, elements)
	case 'x':
		return hex_element(body, elements)
	case 'u', 'U':
		return universal_element(body, elements)
	case:
		append(elements, Element{u32(next), false}) // \' \" \? \\
	}
	return 1
}

// octal_element adds an octal escape of up to three digits.
@(private = "file")
octal_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	value := u32(body[1] - '0')
	taken := 1
	for taken < 3 && 1 + taken < len(body) && body[1 + taken] >= '0' && body[1 + taken] <= '7' {
		value = value * 8 + u32(body[1 + taken] - '0')
		taken += 1
	}
	append(elements, Element{value, true})
	return taken
}

// hex_element adds a \x escape of as many digits as follow it.
@(private = "file")
hex_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	value: u32
	taken := 1
	for 1 + taken < len(body) && is_hex_digit(body[1 + taken]) {
		value = value * 16 + u32(hex_digit_value(body[1 + taken]))
		taken += 1
	}
	append(elements, Element{value, true})
	return taken
}

// universal_element adds a \u or \U universal character name.
@(private = "file")
universal_element :: proc(body: string, elements: ^[dynamic]Element) -> int {
	length := body[1] == 'u' ? 4 : 8
	value: u32
	for digit in body[2:2 + length] {
		value = value * 16 + u32(hex_digit_value(u8(digit)))
	}
	append(elements, Element{value, false})
	return 1 + length
}

// encode_element writes one element in the unit width of the literal kind:
// UTF-8 bytes, UTF-16 or UTF-32 units, the wide ones little endian. Raw
// elements are code units already and are written as they are.
@(private = "file")
encode_element :: proc(b: ^strings.Builder, element: Element, kind: LiteralKind) {
	write_unit :: proc(b: ^strings.Builder, unit: u32, width: int) {
		for k in 0 ..< width {
			strings.write_byte(b, u8(unit >> u32(8 * k)))
		}
	}
	switch kind {
	case .Narrow, .Utf8:
		if element.raw {
			strings.write_byte(b, u8(element.value))
		} else {
			strings.write_rune(b, rune(element.value))
		}
	case .Char16:
		if element.raw || element.value < 0x10000 {
			write_unit(b, element.value, 2)
		} else {
			value := element.value - 0x10000
			write_unit(b, 0xD800 + (value >> 10), 2)
			write_unit(b, 0xDC00 + (value & 0x3FF), 2)
		}
	case .Char32, .Wide:
		write_unit(b, element.value, 4)
	}
}

// string_value is the contents of a string literal as the bytes of its array,
// without the terminating zero. u, U and L strings use 2, 4 and 4 byte units,
// little endian (wchar_t is assumed to be 32 bits).
@(private = "file")
string_value :: proc(elements: []Element, kind: LiteralKind) -> string {
	b := strings.builder_make(context.temp_allocator)
	for element in elements {
		encode_element(&b, element, kind)
	}
	return strings.to_string(b)
}

// char_value is the value of a character constant. An unprefixed constant is
// built from its bytes as gcc does: one byte is a signed char, more are shifted
// into an int (the last four count). A prefixed one has the value of its last
// character in the unit of its type (u8: char, u: 16 bits, U: 32 bits, L: a
// signed 32 bit wchar_t).
@(private = "file")
char_value :: proc(elements: []Element, kind: LiteralKind) -> u64 {
	if kind == .Narrow {
		b := strings.builder_make(context.temp_allocator)
		for element in elements {
			encode_element(&b, element, .Narrow)
		}
		bytes := transmute([]u8)strings.to_string(b)
		if len(bytes) == 1 {
			return u64(i64(i8(bytes[0])))
		}
		value: u32
		for byte in bytes {
			value = value << 8 | u32(byte)
		}
		return u64(i64(i32(value)))
	}
	last := elements[len(elements) - 1].value
	switch kind {
	case .Utf8:
		return u64(last & 0xFF)
	case .Char16:
		return u64(last & 0xFFFF)
	case .Char32:
		return u64(last)
	case .Wide:
		return u64(i64(i32(last)))
	case .Narrow:
	}
	return 0
}

// scan_escape scans one escape sequence, starting at its backslash, and reports
// it when it is not valid.
@(private = "file")
scan_escape :: proc(lexer: ^Lexer) -> bool {
	start := lexer.pos
	lexer.pos += 1
	if lexer.pos >= len(lexer.source) {
		return true // the literal is unterminated, which scan_quoted reports
	}
	span :: proc(lexer: ^Lexer, start: int) -> Span {
		return Span{source = lexer.id, start = start, end = lexer.pos}
	}
	hex_digits :: proc(lexer: ^Lexer, limit: int) -> (count: int, value: u32) {
		for count < limit && lexer.pos < len(lexer.source) && is_hex_digit(at(lexer)) {
			value = value * 16 + u32(hex_digit_value(at(lexer)))
			lexer.pos += 1
			count += 1
		}
		return
	}

	c := at(lexer)
	switch c {
	case '\'', '"', '?', '\\', 'a', 'b', 'f', 'n', 'r', 't', 'v':
		lexer.pos += 1
		return true
	case '0' ..= '7':
		for count := 0; count < 3 && at(lexer) >= '0' && at(lexer) <= '7'; count += 1 {
			lexer.pos += 1
		}
		return true
	case 'x':
		lexer.pos += 1
		if count, _ := hex_digits(lexer, max(int)); count == 0 {
			diag_error(lexer.diags, span(lexer, start), "\\x used with no following hex digits")
			return false
		}
		return true
	case 'u', 'U':
		lexer.pos += 1
		length := c == 'u' ? 4 : 8
		count, value := hex_digits(lexer, length)
		text := lexer.source[start:lexer.pos]
		if count < length {
			diag_error(lexer.diags, span(lexer, start), "incomplete universal character name '%s'", text)
			return false
		}
		// 6.4.3: not above 10FFFF, not a surrogate, and not a basic character
		// or control character (except $, @ and `).
		basic := value < 0xA0 && value != '$' && value != '@' && value != '`'
		if value > 0x10FFFF || (value >= 0xD800 && value <= 0xDFFF) || basic {
			diag_error(lexer.diags, span(lexer, start), "invalid universal character name '%s'", text)
			return false
		}
		return true
	}
	_, size := utf8.decode_rune_in_string(lexer.source[lexer.pos:])
	lexer.pos += max(size, 1)
	diag_error(lexer.diags, span(lexer, start), "unknown escape sequence '%s'", lexer.source[start:lexer.pos])
	return false
}

// ident_starts_here reports whether an identifier begins at the current
// position: a letter, _, $, any non-ASCII byte (checked by scan_identifier) or
// a universal character name (\u or \U).
@(private = "file")
ident_starts_here :: proc(lexer: ^Lexer) -> bool {
	c := at(lexer)
	return is_ident_start(c) || (c == '\\' && (at(lexer, 1) == 'u' || at(lexer, 1) == 'U'))
}

// ucn_allowed_in_identifier follows C11 Annex D. Characters in the second
// table (combining marks) may not start an identifier.
ucn_allowed_in_identifier :: proc(value: rune, first: bool) -> bool {
	@(static) ranges := [?][2]rune {
		{0x00A8, 0x00A8}, {0x00AA, 0x00AA}, {0x00AD, 0x00AD}, {0x00AF, 0x00AF},
		{0x00B2, 0x00B5}, {0x00B7, 0x00BA}, {0x00BC, 0x00BE}, {0x00C0, 0x00D6},
		{0x00D8, 0x00F6}, {0x00F8, 0x00FF}, {0x0100, 0x167F}, {0x1681, 0x180D},
		{0x180F, 0x1FFF}, {0x200B, 0x200D}, {0x202A, 0x202E}, {0x203F, 0x2040},
		{0x2054, 0x2054}, {0x2060, 0x206F}, {0x2070, 0x218F}, {0x2460, 0x24FF},
		{0x2776, 0x2793}, {0x2C00, 0x2DFF}, {0x2E80, 0x2FFF}, {0x3004, 0x3007},
		{0x3021, 0x302F}, {0x3031, 0x303F}, {0x3040, 0xD7FF}, {0xF900, 0xFD3D},
		{0xFD40, 0xFDCF}, {0xFDF0, 0xFE44}, {0xFE47, 0xFFFD},
	}
	@(static) not_first := [?][2]rune{{0x0300, 0x036F}, {0x1DC0, 0x1DFF}, {0x20D0, 0x20FF}, {0xFE20, 0xFE2F}}
	allowed := false
	for r in ranges {
		if value >= r[0] && value <= r[1] {
			allowed = true
			break
		}
	}
	// Planes 1 to 14, except the last two code points of each plane.
	if value >= 0x10000 && value <= 0xEFFFD && (value & 0xFFFF) < 0xFFFE {
		allowed = true
	}
	if allowed && first {
		for r in not_first {
			if value >= r[0] && value <= r[1] {
				return false
			}
		}
	}
	return allowed
}

// scan_identifier scans an identifier, checking every non-ASCII part: bytes
// that are not valid UTF-8, characters Annex D does not allow, and universal
// character names (\uXXXX, \UXXXXXXXX). Each bad part is reported. When there
// was one, the identifier is skipped and false returned.
@(private = "file")
scan_identifier :: proc(lexer: ^Lexer, start: int) -> (Token, bool) {
	valid := true
	span :: proc(lexer: ^Lexer, from, to: int) -> Span {
		return Span{source = lexer.id, start = from, end = to}
	}
	for lexer.pos < len(lexer.source) {
		c := at(lexer)
		first := lexer.pos == start
		if c < 0x80 && is_ident_char(c) {
			lexer.pos += 1
		} else if c >= 0x80 {
			value, size := utf8.decode_rune_in_string(lexer.source[lexer.pos:])
			if value == utf8.RUNE_ERROR && size <= 1 {
				diag_error(lexer.diags, span(lexer, lexer.pos, lexer.pos + 1), "invalid UTF-8 byte 0x%02X in identifier", c)
				lexer.pos += 1
				valid = false
			} else {
				if !ucn_allowed_in_identifier(value, first) {
					diag_error(lexer.diags, span(lexer, lexer.pos, lexer.pos + size), "character U+%04X is not allowed %s an identifier", value, first ? "at the start of" : "in")
					valid = false
				}
				lexer.pos += size
			}
		} else if c == '\\' && (at(lexer, 1) == 'u' || at(lexer, 1) == 'U') {
			from := lexer.pos
			length := at(lexer, 1) == 'u' ? 4 : 8
			lexer.pos += 2
			count: int
			value: u32
			for count < length && lexer.pos < len(lexer.source) && is_hex_digit(at(lexer)) {
				value = value * 16 + u32(hex_digit_value(at(lexer)))
				lexer.pos += 1
				count += 1
			}
			name := lexer.source[from:lexer.pos]
			if count < length {
				diag_error(lexer.diags, span(lexer, from, lexer.pos), "incomplete universal character name '%s'", name)
				valid = false
			} else if value > 0x10FFFF || !ucn_allowed_in_identifier(rune(value), first) {
				diag_error(lexer.diags, span(lexer, from, lexer.pos), "universal character name '%s' is not allowed %s an identifier", name, first ? "at the start of" : "in")
				valid = false
			}
		} else {
			break
		}
	}
	if !valid {
		return {}, false
	}
	text := lexer.source[start:lexer.pos]
	token := make_token(lexer, token_keyword(text), start, lexer.pos)
	if token.kind == .Identifier {
		token.name = intern_identifier(lexer, text)
	}
	return token, true
}

// intern_identifier interns the name of an identifier. Universal character
// names are written out as UTF-8 first, so \u00e9 and the character itself are
// the same name. The text has been checked by scan_identifier.
@(private = "file")
intern_identifier :: proc(lexer: ^Lexer, text: string) -> StringId {
	if !strings.contains_rune(text, '\\') {
		return pool_intern_string(lexer.pool, text)
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	for i := 0; i < len(text); {
		if text[i] == '\\' {
			length := text[i + 1] == 'u' ? 4 : 8
			value: u32
			for digit in text[i + 2:i + 2 + length] {
				value = value * 16 + u32(hex_digit_value(u8(digit)))
			}
			strings.write_rune(&b, rune(value))
			i += 2 + length
		} else {
			strings.write_byte(&b, text[i])
			i += 1
		}
	}
	return pool_intern_string(lexer.pool, strings.to_string(b))
}

// scan_number scans a preprocessing number (6.4.8) and checks it with
// number_parse. An invalid number is reported and skipped, and false returned.
@(private = "file")
scan_number :: proc(lexer: ^Lexer) -> (Token, bool) {
	start := lexer.pos
	for lexer.pos < len(lexer.source) {
		c := at(lexer)
		if (c == 'e' || c == 'E' || c == 'p' || c == 'P') && (at(lexer, 1) == '+' || at(lexer, 1) == '-') {
			lexer.pos += 2
		} else if c == '.' || is_ident_char(c) {
			lexer.pos += 1
		} else {
			break
		}
	}
	number, error := number_parse(lexer.source[start:lexer.pos])
	if problem, failed := error.?; failed {
		span := Span{source = lexer.id, start = start + problem.offset, end = start + problem.offset + problem.length}
		diag_error(lexer.diags, span, "%s", problem.message)
		return {}, false
	}
	return make_token(lexer, number.kind == .Float ? .Float : .Integer, start, lexer.pos), true
}

// lexer_scan scans one token and tells it about the trivia before it.
@(private = "file")
lexer_scan :: proc(lexer: ^Lexer) -> Token {
	if lexer.quiet {
		lexer.diags.suppress += 1
	}
	token := lexer_scan_token(lexer)
	if lexer.quiet {
		lexer.diags.suppress -= 1
	}
	token.at_line_start = lexer.newline
	token.space_before = lexer.space
	if token.kind != .LineEnd {
		lexer.newline = false
		lexer.space = false
	}
	return token
}

// lexer_line_ends reports whether the next token is on another line (or the
// source is used up), without scanning it. The buffer must be empty, which it
// is when fill_limit is 1 and tokens are only taken with lexer_next. This is
// what lets the preprocessor read a directive line by line.
lexer_line_ends :: proc(lexer: ^Lexer) -> bool {
	assert(lexer.count == 0)
	if lexer.quiet {
		lexer.diags.suppress += 1
	}
	unterminated := skip_trivia(lexer)
	if unterminated >= 0 {
		span := Span{source = lexer.id, start = unterminated, end = lexer.pos}
		diag_error(lexer.diags, span, "unterminated block comment")
	}
	if lexer.quiet {
		lexer.diags.suppress -= 1
	}
	return lexer.newline || lexer.pos >= len(lexer.source)
}

@(private = "file")
lexer_scan_token :: proc(lexer: ^Lexer) -> Token {
	recovering := false
	for {
		if recovering && lexer.line_only {
			// An error was skipped. If a line break follows, stop here.
			unterminated := skip_trivia(lexer)
			if unterminated >= 0 {
				span := Span{source = lexer.id, start = unterminated, end = lexer.pos}
				diag_error(lexer.diags, span, "unterminated block comment")
			}
			if lexer.newline || lexer.pos >= len(lexer.source) {
				return make_token(lexer, .LineEnd, lexer.pos, lexer.pos)
			}
		}
		recovering = true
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
		if ident_starts_here(lexer) {
			if token, ok := scan_identifier(lexer, start); ok {
				return token
			}
			continue
		}
		if is_digit(c) || (c == '.' && is_digit(at(lexer, 1))) {
			if token, ok := scan_number(lexer); ok {
				return token
			}
			continue
		}

		if punctuator, ok := match_punctuator(lexer.source[start:]); ok {
			lexer.pos += len(punctuator.spelling)
			return make_token(lexer, punctuator.kind, start, lexer.pos)
		}

		// A byte that starts nothing. A run of them is reported as one error.
		lexer.pos += 1
		for lexer.pos < len(lexer.source) && !starts_token(lexer) {
			lexer.pos += 1
		}
		span := Span{source = lexer.id, start = start, end = lexer.pos}
		if lexer.pos - start == 1 {
			diag_error(lexer.diags, span, "unexpected character %q", rune(c))
		} else {
			diag_error(lexer.diags, span, "unexpected characters '%s'", lexer.source[start:lexer.pos])
		}
	}
}

@(private = "file")
match_punctuator :: proc(rest: string) -> (Punctuator, bool) {
	for punctuator in PUNCTUATORS {
		if strings.has_prefix(rest, punctuator.spelling) {
			return punctuator, true
		}
	}
	return {}, false
}

// starts_token reports whether a token, whitespace or a line splice begins at
// the current position, that is, whether the run of stray bytes ends here.
@(private = "file")
starts_token :: proc(lexer: ^Lexer) -> bool {
	c := at(lexer)
	switch {
	case c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f':
		return true
	case c == '\\' && (at(lexer, 1) == '\n' || (at(lexer, 1) == '\r' && at(lexer, 2) == '\n')):
		return true
	case c == '"' || c == '\'' || ident_starts_here(lexer) || is_digit(c):
		return true
	}
	_, is_punctuator := match_punctuator(lexer.source[lexer.pos:])
	return is_punctuator
}
