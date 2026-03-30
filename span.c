#include "dreamc.h"
#include <ctype.h>

struct Span span_to_trimed(struct Span span)
{
	struct Span result = span;

	while (isspace(result.start[result.len - 1]) && result.len > 0)
	{
		result.len -= 1;
	}

	while (isspace(*result.start) && *result.start != '\0' && result.len != 0)
	{
		result.start += 1;
		result.len -= 1;
	}

	return result;
}
