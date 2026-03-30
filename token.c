#include "dreamc.h"

static const char *TOKEN_KIND_LIT[] =
{
	[TK_IDENT]          = "ident",
	[TK_KEYWORD]        = "keyword",
	[TK_CUSTOM_KEYWORD] = "custom_keyword",

	[TK_OPEN_PAREN]     = "open_paren",  // "("
	[TK_CLOSE_PAREN]    = "close_paren", // ")"

	[TK_PLUS]           = "plus",        // "+"
	[TK_MINUS]          = "minus",       // "-"
	[TK_STAR]           = "star",        // "*"
	[TK_FSLASH]         = "fslash",      // "/"

	[TK_INT]            = "int",
	[TK_FLOAT]          = "float",
	[TK_STR]            = "str",
	[TK_EOF]            = "eof",
};

struct Span token_to_span(struct Token token)
{
	return Span(token.start, token.len);
}

void print_token(FILE *f, struct Token token)
{
	fprintf(f, "Token(%s, \"%.*s\")", TOKEN_KIND_LIT[token.kind], (int)token.len, token.start);
}

void print_tokenln(FILE *f, struct Token token)
{
	print_token(f, token);
	fprintf(f, "\n");
}
