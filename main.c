#include <stdio.h>
#include <locale.h>
#define MY_ALLOCATOR_IMPL
#define MY_ARENA_ALLOCATOR_IMPL
#define MY_C_ALLOCATOR_IMPL
#include "dreamc.h"

char *read_entire_file(const char *path)
{
	FILE *f = fopen(path, "r");
	if (f == NULL) Exit(1);

	fseek(f, 0, SEEK_END);
	const size_t size = ftell(f);
	rewind(f);

	char *result = make(size * sizeof(char) + 2);
	result[0] = '\0';

	const size_t readed = fread(result + 1, sizeof(char), size, f);
	if (readed != size) Exit(1);

	result[size + 1] = '\0';

	return result + 1;
}

int main(int argc, char *argv[argc])
{
	setlocale(LC_ALL, "C.UTF-8");

	struct Allocator c_allocator = get_c_allocator();
	struct Arena arena = Arena(c_allocator);
	struct Allocator allocator = arena_get_allocator(&arena);
	set_default_allocator(allocator);

	char *src = read_entire_file(argv[1]);

	struct TokenList tokens = {0};
	Error err = scan_entire_string(src, &tokens);
	if (err)
	{
		arena_free(&arena);
		return 1;
	}

	arreach(tokens, i)
	{
		struct Token token = tokens.items[i];
		print_token(stdout, token);
		fprintf(stdout, "\n");
	}

	struct ASTNode *ast;
	parse(tokens, &ast);

	arena_free(&arena);
	return 0;
}
