#include "dreamc.h"

noreturn void error(const char *fmt, ...)
{
	va_list args;
	va_start(args, fmt);
	vfprintf(stderr, fmt, args);
	fprintf(stderr, "\n");
	Exit(1);
}

static struct Span get_full_line(struct Span span)
{
	struct Span result = span;
	while (result.start[-1] != '\0' && result.start[-1] != '\n')
	{
		result.start -= 1;
	}

	while (result.start[result.len] != '\0' && result.start[result.len] != '\n')
	{
		result.len += 1;
	}

	return result;
}

static int get_line_number(char *str)
{
	int line = 1;
	for (char *current = str;
		 *current != '\0';
		 current -= 1)
	{
		if (*current == '\n')
		{
			line += 1;
		}
	}

	return line;
}

noreturn void error_at(char *start, const char *fmt, ...)
{
	const int line_no = get_line_number(start);
	const struct Span line = span_to_trimed(get_full_line(Span(start, 1)));

	int indent = fprintf(stderr, "(?):%d: Error: ", line_no);
	fprintf(stderr, "%.*s\n", SPAN_FMT(line));

	int pos = display_width(line.start, (int)((uintptr_t)start - (uintptr_t)line.start)) + indent;

	fprintf(stderr, "%*s ^ ", pos - 1, "");

	va_list args;
	va_start(args, fmt);
	vfprintf(stderr, fmt, args);
	fprintf(stderr, "\n");

	Exit(1);
}

noreturn void error_at_token(struct Token token, const char *fmt, ...)
{
	va_list args;
	va_start(args, fmt);
	verror_at_token(token, fmt, args);
}

noreturn void verror_at_token(struct Token token, const char *fmt, va_list args)
{
	const struct Span line = span_to_trimed(get_full_line(token_to_span(token)));

	int indent = fprintf(stderr, "(?):%d: Error: ", token.line);
	fprintf(stderr, "%.*s\n", SPAN_FMT(line));

	int pos = display_width(line.start, (int)((uintptr_t)token.start - (uintptr_t)line.start)) + indent;

	fprintf(stderr, "%*s ^ ", pos - 1, "");

	vfprintf(stderr, fmt, args);
	fprintf(stderr, "\n");

	Exit(1);
}
