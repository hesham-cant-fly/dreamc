#include "dreamc.h"

struct Scanner {
	struct TokenList tokens;
	char *start, *current;
	uint32_t line, current_line;
	bool has_error, ended;
};

static bool ended(const struct Scanner *self)
{
	return self->ended;
}

static uint32_t peek(struct Scanner *self)
{
	if (ended(self)) return '\0';
	const uint32_t result = decode_utf8(NULL, self->current);
	if (result == '\0') self->ended = true;
	return result;
}

static uint32_t advance(struct Scanner *self)
{
	if (ended(self)) return '\0';
	const uint32_t result = decode_utf8(&self->current, self->current);
	if (result == '\0') self->ended = true;
	if (result == '\n') self->current_line += 1;
	return result;
}

static bool check(struct Scanner *self, uint32_t ch)
{
	if (ended(self)) return false;
	return peek(self) == ch;
}

static uint32_t advance_if_eq(struct Scanner *self, uint32_t ch)
{
	if (check(self, ch))
	{
		return advance(self);
	}
	return '\0';
}

static bool matches(struct Scanner *self, char *str)
{
	const size_t str_len = strlen(str);
	const bool result = strncmp(self->current, str, str_len) == 0;
	if (!result) return false;

	for (size_t i=0; i<str_len; i+=1) {
		advance(self);
	}

	return true;
}

static bool matches_any(struct Scanner *self, char *str)
{
	const size_t str_len = strlen(str);
	for (size_t i=0; i < str_len; i += 1)
	{
		if (advance_if_eq(self, str[i]))
		{
			return true;
		}
	}
	return false;
}

static void advance_until(struct Scanner *self, uint32_t ch)
{
	while (!check(self, ch))
	{
		advance(self);
	}
}

static void advance_all(struct Scanner *self, char *str)
{
	while (matches_any(self, str));
}

static struct Token *add_token(struct Scanner *self, enum TokenKind kind)
{
	marrpush(
		self->tokens,
		Token(
			kind,
			self->start,
			self->current,
			.line = self->line));
	return &self->tokens.items[self->tokens.len - 1];
}

static void scan_lexem(struct Scanner *self)
{
	const uint32_t ch = peek(self);

	// skip single line comment
	if (matches(self, "//"))
	{
		advance_until(self, '\n');
		return;
	}

	// skip block comment
	if (matches(self, "/*"))
	{
		char *q = strstr(self->current, "*/");
		if (!q) error_at(self->current, "unclosed block comment");
		self->current = q + 2;
		return;
	}

	// numbers (float and integers)
	if (matches_any(self, "0123456789"))
	{
		advance_all(self, "0123456789");
		const bool is_float = advance_if_eq(self, '.');
		if (is_float) advance_all(self, "0123456789");
		add_token(self, is_float ? TK_FLOAT : TK_INT);
		return;
	}

	if (advance_if_eq(self, '('))
	{
		add_token(self, TK_OPEN_PAREN);
		return;
	}

	if (advance_if_eq(self, ')'))
	{
		add_token(self, TK_CLOSE_PAREN);
		return;
	}

	if (advance_if_eq(self, '+'))
	{
		add_token(self, TK_PLUS);
		return;
	}

	if (advance_if_eq(self, '-'))
	{
		add_token(self, TK_MINUS);
		return;
	}

	if (advance_if_eq(self, '*'))
	{
		add_token(self, TK_STAR);
		return;
	}

	if (advance_if_eq(self, '/'))
	{
		add_token(self, TK_FSLASH);
		return;
	}

	if (ch == '\0') return;

	error_at(self->current, "invalid character: '%lc'", ch);
}

static void start_scanning(struct Scanner *self)
{
	while (!ended(self))
	{
		advance_all(self, " \n\t\r");

		self->line = self->current_line;
		self->start = self->current;
		scan_lexem(self);
	}
}

Error scan_entire_string(char *input, struct TokenList *out)
{
	struct Scanner scanner = {
		.tokens = marrinit(struct TokenList, get_c_allocator()),
		.start = input,
		.current = input,
		.line = 1,
		.current_line = 1,
	};

	start_scanning(&scanner);
	if (scanner.has_error)
	{
		marrfree(scanner.tokens);
		return ERROR;
	}

	add_token(&scanner, TK_EOF);

	*out = scanner.tokens;

	return OK;
}
