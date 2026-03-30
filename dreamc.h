#ifndef DREAMC_H_
#define DREAMC_H_

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdnoreturn.h>
#include <stdarg.h>
#include <stdio.h>
#include "include/my_allocator.h"
#include "include/my_c_allocator.h"
#include "include/my_arena_allocator.h"
#include "include/my_array.h"

#ifdef DEBUG
# define Break() __asm__("int3")
#else
# define Break() do {} while (0)
#endif
#define Exit(...) \
	do { \
		Break(); \
		exit(__VA_ARGS__); \
	} while (0)

typedef enum Error {
	OK = 0,
	ERROR = 1,
} Error;

//
// span.c
//

struct Span {
	char *start;
	uint32_t len;
};

#define Span(...) ((struct Span) { __VA_ARGS__ })
#define SPAN_FMT(...) ((int)(__VA_ARGS__).len), (__VA_ARGS__).start

struct Span span_to_trimed(struct Span span);

//
// token.c
//

enum TokenKind {
	TK_IDENT = 1,
	TK_KEYWORD,
	TK_CUSTOM_KEYWORD,

	TK_OPEN_PAREN,  // "("
	TK_CLOSE_PAREN, // ")"

	TK_PLUS,        // "+"
	TK_MINUS,       // "-"
	TK_STAR,        // "*"
	TK_FSLASH,      // "/"

	TK_INT,
	TK_FLOAT,
	TK_STR,
	TK_EOF,
};

struct Token {
	enum TokenKind kind;
	char *start;
	uint32_t len;
	uint32_t line;

	union {
		int64_t ival;
		long double fval;
		char *str;
	};
};

#define Token(kind_, start_, end_, ...) \
	(struct Token) { \
		.kind = (kind_), \
		.start = (start_), \
		.len = (uint32_t)((uintptr_t)(end_) - (uintptr_t)(start_)), \
		__VA_ARGS__ \
	}

#define TOKEN_FMT(...) SPAN_FMT(token_to_span(__VA_ARGS__))

struct TokenList {
	struct Allocator allocator;
	size_t len;
	size_t cap;
	struct Token *items;
};

struct Span token_to_span(struct Token token);
void print_token(FILE *f, struct Token token);
void print_tokenln(FILE *f, struct Token token);

//
// ast.c
//

struct ASTNode {
	struct ASTNode *next;

	enum ASTNodeKind {
		ND_BINARY,   // lhs, rhs, op
		ND_UNARY,    // rhs, op
		ND_PRIMARY,  // struct Token token
		ND_GROUPING, // struct ASTNode *body
	} kind;

	union {
		struct ASTNode *body; // ND_GROUPING
		struct Token token;   // ND_PRIMARY
		struct {              // ND_BINARY, ND_UNARY
			struct ASTNode *lhs;
			struct ASTNode *rhs;
			struct Token op;
		};
	};
};

//
// unicode.c
//
int encode_utf8(char *out, uint32_t c);
uint32_t decode_utf8(char **new_pos, char *p);
bool is_ident1(uint32_t c);
bool is_ident2(uint32_t c);
int display_width(char *p, int len);

//
// error.c
//
noreturn void error_at(char *start, const char *fmt, ...);
noreturn void error_at_token(struct Token token, const char *fmt, ...);
noreturn void verror_at_token(struct Token token, const char *fmt, va_list args);

//
// scanner.c
//
Error scan_entire_string(char *input, struct TokenList *out);

//
// parser.c
//
Error parse(const struct TokenList tokens, struct ASTNode **out);

#endif // !DREAMC_H_
