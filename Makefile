CLINK_FLAGS:=
CFLAGS:=-std=c11 -fsanitize=undefined
CC:=clang

DEBUG_FLAGS:=-g -O0 -DDEBUG -Wall -Wextra -Wpedantic -Werror -Wno-unused-function
RELEASE_FLAGS:=-O2

EXE:=dreamc

BUILD_DIR:=build

SRCS:=$(wildcard *.c)
OBJS:=$(SRCS:.c=.o)

.PHONY: run clean debug release

all: debug

debug: CFLAGS += $(DEBUG_FLAGS)
debug: $(EXE)

release: CFLAGS += $(RELEASE_FLAGS)
release: $(EXE)

$(EXE): $(OBJS)
	etags *.[ch]
	$(CC) $(CFLAGS) $(CLINK_FLAGS) -o $@ $^

$(OBJS): dreamc.h

dreamc.h: include/my_allocator.h include/my_c_allocator.h include/my_arena_allocator.h include/my_array.h

run: $(all)
	./$(EXE)

clean:
	rm -rdf $(OBJS) $(EXE)
