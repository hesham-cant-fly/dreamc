#include "dreamc.h"

struct Parser {
	struct TokenList tokens;
	size_t current;
	bool has_error;
};

enum Precedence {
	PREC_NONE,
	PREC_ASSIGNMENT, // = (unimplemented)
	PREC_TERM,		 // + -
	PREC_FACTOR,	 // * /
	PREC_UNARY,		 // - +
	PREC_PRIMARY
};

typedef struct ASTNode *(*ParsePrefixFn)(struct Parser *);
typedef struct ASTNode *(*ParseInfixFn)(struct Parser *, struct ASTNode *lhs);

struct ParserRule {
	ParsePrefixFn prefix;
	ParseInfixFn infix;
	enum Precedence precedence;
	bool right_assoc;
};

static struct ParserRule get_rule(struct Token token);
static struct ASTNode *expr(struct Parser *self);
static struct ASTNode *parse_precedence(struct Parser *self, enum Precedence prec);

static struct Token peek(const struct Parser *self);

static bool ended(const struct Parser *self)
{
	return self->current >= self->tokens.len || peek(self).kind == TK_EOF;
}

static struct Token get_eof(const struct Parser *self)
{
	return self->tokens.items[self->tokens.len - 1];
}

static struct Token get_pre_eof(const struct Parser *self)
{
	return self->tokens.items[self->tokens.len - 2];
}

static struct Token peek(const struct Parser *self)
{
	return self->tokens.items[self->current];
}

static struct Token advance(struct Parser *self)
{
	if (ended(self)) return (struct Token){0};
	struct Token token = peek(self);
	self->current += 1;
	return token;
}

static struct Token previous(const struct Parser *self)
{
	return self->tokens.items[self->current - 1];
}

static bool check(const struct Parser *self, const enum TokenKind kind)
{
	if (ended(self)) return false;
	return peek(self).kind == kind;
}

#define match(_self, ...) _match((_self), __VA_ARGS__, (enum TokenKind){0})
static bool _match(struct Parser *self, ...)
{
	va_list args;
	va_start(args, self);
	for (;;)
	{
		enum TokenKind kind = va_arg(args, enum TokenKind);
		if (kind == 0) break;
		if (check(self, kind))
		{
			advance(self);
			return true;
		}
	}
	va_end(args);

	return false;
}

static struct Token consume(struct Parser *self, enum TokenKind kind, const char *fmt, ...)
{
	if (match(self, kind))
	{
		return previous(self);
	}

	struct Token current = peek(self);
	va_list args;
	va_start(args, fmt);
	verror_at_token(current, fmt, args);
}

struct ASTNode *binary(struct Parser *self, struct ASTNode *lhs)
{
	struct Token op = previous(self);

	struct ParserRule rule = get_rule(op);
	enum Precedence precedence = rule.precedence + 1;
	if (rule.right_assoc) {
		precedence = rule.precedence;
	}

	struct ASTNode *rhs = parse_precedence(self, precedence);
	return new(
		struct ASTNode,
		.kind = ND_BINARY,
		.lhs = lhs,
		.rhs = rhs,
		.op = op);
}

static struct ASTNode *unary(struct Parser *self)
{
	struct Token op	= previous(self);
	struct ASTNode *rhs = parse_precedence(self, PREC_UNARY);
	return new(
		struct ASTNode,
		.kind = ND_UNARY,
		.op = op,
		.rhs = rhs);
}

static struct ASTNode *primary(struct Parser *self)
{
	struct Token lit = previous(self);
	return new(
		struct ASTNode,
		.kind = ND_PRIMARY,
		.token = lit);
}

static struct ASTNode *grouping(struct Parser *self)
{
	struct ASTNode *child = expr(self);
	consume(self, TK_CLOSE_PAREN, "Expected ')', got '%.*s' instead.", TOKEN_FMT(peek(self)));
	return new(
		struct ASTNode,
		.kind = ND_GROUPING,
		.body = child);
}

struct ParserRule get_rule_from_kind(enum TokenKind kind)
{
	switch (kind)
	{
	case TK_OPEN_PAREN: return (struct ParserRule){ grouping, NULL,   PREC_PRIMARY, false };
	case TK_PLUS:       return (struct ParserRule){ unary,    binary, PREC_TERM,    false };
	case TK_MINUS:      return (struct ParserRule){ unary,    binary, PREC_TERM,    false };
	case TK_STAR:       return (struct ParserRule){ NULL,     binary, PREC_FACTOR,  false };
	case TK_FSLASH:     return (struct ParserRule){ NULL,     binary, PREC_FACTOR,  false };
	case TK_INT:        return (struct ParserRule){ primary,  NULL,   PREC_PRIMARY, false };
	case TK_FLOAT:      return (struct ParserRule){ primary,  NULL,   PREC_PRIMARY, false };
	default:            return (struct ParserRule){ NULL,     NULL,   PREC_NONE,    false };
	}
}

static struct ParserRule get_rule(struct Token token)
{
	return get_rule_from_kind(token.kind);
}

static struct ASTNode *parse_precedence(struct Parser *self, enum Precedence precedence)
{
	if (ended(self))
	{
		error_at_token(
			get_pre_eof(self),
			"Incomplete expression.");
	}

	struct Token token = advance(self);
	ParsePrefixFn prefix_rule = get_rule(token).prefix;
	if (prefix_rule == NULL)
	{
		error_at_token(
			token,
			"Expected an expression, got `%.*s` instead.",
			(int)token.len,
			token.start);
	}

	struct ASTNode *left = prefix_rule(self);

	struct ParserRule rule;
	for (rule = get_rule(peek(self));
		 (!ended(self)) && precedence <= rule.precedence;
		 rule  = get_rule(peek(self)))
	{
		struct Token tok = advance(self);
		ParseInfixFn infix_rule = get_rule(tok).infix;
		if (infix_rule == NULL)
		{
			error_at_token(
				token,
				"`%.*s` is not a valid operator.",
				(int)token.len,
				token.start
			);
		}

		left = infix_rule(self, left);
	}

	return left;
}

static struct ASTNode *expr(struct Parser *self)
{
	return parse_precedence(self, PREC_ASSIGNMENT);
}

Error parse(const struct TokenList tokens, struct ASTNode **out)
{
	struct Parser parser = {
		.tokens = tokens,
	};

	*out = expr(&parser);

	return OK;
}
