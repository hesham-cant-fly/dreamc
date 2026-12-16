package main

// Tokens for C11. A token is a kind plus the span of its text in the source;
// the lexeme is recovered by slicing the source with the span.

TokenKind :: enum u8 {
	Eof,

	Identifier,
	Integer,       // 42, 0x2A, 052, 42ul
	Float,         // 1.5, 1e9f, 0x1p3
	PpNumber,      // a preprocessing number that is not a constant: 1e, 0x, 10x2
	Char,          // 'a', L'a', u'a', U'a', u8'a'
	String,        // "s", L"s", u8"s", u"s", U"s"

	// Keywords
	KwAuto,
	KwBreak,
	KwCase,
	KwChar,
	KwConst,
	KwContinue,
	KwDefault,
	KwDo,
	KwDouble,
	KwElse,
	KwEnum,
	KwExtern,
	KwFloat,
	KwFor,
	KwGoto,
	KwIf,
	KwInline,
	KwInt,
	KwLong,
	KwRegister,
	KwRestrict,
	KwReturn,
	KwShort,
	KwSigned,
	KwSizeof,
	KwStatic,
	KwStruct,
	KwSwitch,
	KwTypedef,
	KwUnion,
	KwUnsigned,
	KwVoid,
	KwVolatile,
	KwWhile,
	KwAlignas,
	KwAlignof,
	KwAtomic,
	KwBool,
	KwComplex,
	KwGeneric,
	KwImaginary,
	KwNoreturn,
	KwStaticAssert,
	KwThreadLocal,

	// Punctuators
	LBracket,	// [
	RBracket,	// ]
	LParen,	// (
	RParen,	// )
	LBrace,	// {
	RBrace,	// }
	Dot,	// .
	Arrow,	// ->
	PlusPlus,	// ++
	MinusMinus,	// --
	Amp,	// &
	Star,	// *
	Plus,	// +
	Minus,	// -
	Tilde,	// ~
	Bang,	// !
	Slash,	// /
	Percent,	// %
	Shl,	// <<
	Shr,	// >>
	Lt,	// <
	Gt,	// >
	Le,	// <=
	Ge,	// >=
	EqEq,	// ==
	NotEq,	// !=
	Caret,	// ^
	Pipe,	// |
	AmpAmp,	// &&
	PipePipe,	// ||
	Question,	// ?
	Colon,	// :
	Semicolon,	// ;
	Ellipsis,	// ...
	Assign,	// =
	StarAssign,	// *=
	SlashAssign,	// /=
	PercentAssign,	// %=
	PlusAssign,	// +=
	MinusAssign,	// -=
	ShlAssign,	// <<=
	ShrAssign,	// >>=
	AmpAssign,	// &=
	CaretAssign,	// ^=
	PipeAssign,	// |=
	Comma,	// ,
	Hash,	// #
	HashHash,	// ##
    HashHashHash,	// ###

	// Only produced when the lexer is in line mode (see Lexer.line_only): a
	// lexical error at the end of a line was skipped and nothing else is left on
	// the line. The preprocessor drops it. It has no text.
	LineEnd,
}

Token :: struct {
	kind:  TokenKind,
	span:  Span,
	// Identifier: the name, with universal character names turned into UTF-8,
	// so the escaped and the written form of a name are the same StringId.
	// String: the value of the literal, see lexer.odin. Every other kind:
	// NULL_STRING.
	name:  StringId,
	// Char: the value of the constant, as the two's complement bits of an i64.
	// Every other kind: 0.
	value: u64,
	// The token is the first one on its line (a comment or a line splice before
	// it does not change that). The preprocessor uses it to find directives.
	at_line_start: bool,
	// Whitespace or a comment came directly before the token. Tells a
	// function-like macro definition from an object-like one.
	space_before: bool,
	// The token comes out of a macro expansion. Its span is the one of the macro
	// body token (so the text is right) and `use` is the span of the macro name
	// that was expanded in the file, for locations in diagnostics.
	expanded: bool,
	use: Span,
	// The hide set of the token, an index into Preprocessor.hide_sets: the
	// macros it must not be expanded as (see macro.odin). 0 is the empty set.
	hide: u32,
}

KEYWORDS :: [?]struct {
	spelling: string,
	kind:     TokenKind,
}{
	{"auto", .KwAuto},
	{"break", .KwBreak},
	{"case", .KwCase},
	{"char", .KwChar},
	{"const", .KwConst},
	{"continue", .KwContinue},
	{"default", .KwDefault},
	{"do", .KwDo},
	{"double", .KwDouble},
	{"else", .KwElse},
	{"enum", .KwEnum},
	{"extern", .KwExtern},
	{"float", .KwFloat},
	{"for", .KwFor},
	{"goto", .KwGoto},
	{"if", .KwIf},
	{"inline", .KwInline},
	{"int", .KwInt},
	{"long", .KwLong},
	{"register", .KwRegister},
	{"restrict", .KwRestrict},
	{"return", .KwReturn},
	{"short", .KwShort},
	{"signed", .KwSigned},
	{"sizeof", .KwSizeof},
	{"static", .KwStatic},
	{"struct", .KwStruct},
	{"switch", .KwSwitch},
	{"typedef", .KwTypedef},
	{"union", .KwUnion},
	{"unsigned", .KwUnsigned},
	{"void", .KwVoid},
	{"volatile", .KwVolatile},
	{"while", .KwWhile},
	{"_Alignas", .KwAlignas},
	{"_Alignof", .KwAlignof},
	{"_Atomic", .KwAtomic},
	{"_Bool", .KwBool},
	{"_Complex", .KwComplex},
	{"_Generic", .KwGeneric},
	{"_Imaginary", .KwImaginary},
	{"_Noreturn", .KwNoreturn},
	{"_Static_assert", .KwStaticAssert},
	{"_Thread_local", .KwThreadLocal},
}

// token_keyword returns the keyword kind for an identifier, or .Identifier.
token_keyword :: proc(text: string) -> TokenKind {
	for entry in KEYWORDS {
		if entry.spelling == text {
			return entry.kind
		}
	}
	return .Identifier
}

// token_spelling returns the fixed spelling of a keyword or punctuator, or ""
// for kinds whose text varies (identifiers, constants, strings, Eof).
token_spelling :: proc(kind: TokenKind) -> string {
	for entry in KEYWORDS {
		if entry.kind == kind {
			return entry.spelling
		}
	}
	#partial switch kind {
	case .LBracket:
		return "["
	case .RBracket:
		return "]"
	case .LParen:
		return "("
	case .RParen:
		return ")"
	case .LBrace:
		return "{"
	case .RBrace:
		return "}"
	case .Dot:
		return "."
	case .Arrow:
		return "->"
	case .PlusPlus:
		return "++"
	case .MinusMinus:
		return "--"
	case .Amp:
		return "&"
	case .Star:
		return "*"
	case .Plus:
		return "+"
	case .Minus:
		return "-"
	case .Tilde:
		return "~"
	case .Bang:
		return "!"
	case .Slash:
		return "/"
	case .Percent:
		return "%"
	case .Shl:
		return "<<"
	case .Shr:
		return ">>"
	case .Lt:
		return "<"
	case .Gt:
		return ">"
	case .Le:
		return "<="
	case .Ge:
		return ">="
	case .EqEq:
		return "=="
	case .NotEq:
		return "!="
	case .Caret:
		return "^"
	case .Pipe:
		return "|"
	case .AmpAmp:
		return "&&"
	case .PipePipe:
		return "||"
	case .Question:
		return "?"
	case .Colon:
		return ":"
	case .Semicolon:
		return ";"
	case .Ellipsis:
		return "..."
	case .Assign:
		return "="
	case .StarAssign:
		return "*="
	case .SlashAssign:
		return "/="
	case .PercentAssign:
		return "%="
	case .PlusAssign:
		return "+="
	case .MinusAssign:
		return "-="
	case .ShlAssign:
		return "<<="
	case .ShrAssign:
		return ">>="
	case .AmpAssign:
		return "&="
	case .CaretAssign:
		return "^="
	case .PipeAssign:
		return "|="
	case .Comma:
		return ","
	case .Hash:
		return "#"
	case .HashHash:
		return "##"
	}
	return ""
}

token_is_keyword :: proc(kind: TokenKind) -> bool {
	return kind >= .KwAuto && kind <= .KwThreadLocal
}

token_is_assignment :: proc(kind: TokenKind) -> bool {
	#partial switch kind {
	case .Assign, .StarAssign, .SlashAssign, .PercentAssign, .PlusAssign, .MinusAssign,
	     .ShlAssign, .ShrAssign, .AmpAssign, .CaretAssign, .PipeAssign:
		return true
	}
	return false
}
