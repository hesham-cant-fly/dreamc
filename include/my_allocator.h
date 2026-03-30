#ifndef MY_ALLOCATOR_H_
#define MY_ALLOCATOR_H_

// #define MY_ALLOCATOR_IMPL

#ifdef __cplusplus
extern "C" {
#endif // __cplusplus

#include <stddef.h>
#include <assert.h>
#include <string.h>

struct Allocator {
	struct AllocatorInterface *vtable;
	void *data;
};

struct AllocatorInterface {
	void *(*allocate)(void *self, size_t alignment, size_t size);
	void *(*reallocate)(void *self, void *ptr, size_t alignment, size_t new_size);
	void (*free)(void *self, void *ptr);
};

#define MY_DEFAULT_ALIGNMENT \
	(sizeof(union max_align_t { \
		void *p; \
		long l; \
		double d; \
		long double ld; \
	}))

#define GET_ALIGNMENT(...) _Alignof(__VA_ARGS__)

#define create(allocator_, T_, ...)          (allocator_alloc_with_value((allocator_), GET_ALIGNMENT(T_), sizeof((T_){ __VA_ARGS__ }), &((T_){ __VA_ARGS__ })))
#define alloc(allocator_, align_, size_)     allocator_alloc((allocator_), (align_), (size_))
#define destroy(allocator_, ...)             allocator_free((allocator_), (__VA_ARGS__))
#define recreate(allocator_, align_, new_size_, ...) allocator_realloc((allocator_), (__VA_ARGS__), align_, (new_size_))

#define new(T_, ...)          create((default_allocator_), T_, __VA_ARGS__)
#define make(size_)   alloc((default_allocator_), (MY_DEFAULT_ALIGNMENT), (size_))
#define aligned_make(align_, size_)   alloc((default_allocator_), (align_), (size_))
#define delete(...)           destroy((default_allocator_), (__VA_ARGS__))
#define renew(new_size_, ...) recreate((default_allocator_), (new_size_), (__VA_ARGS__))

extern struct Allocator default_allocator_;

void set_default_allocator(struct Allocator allocator);
struct Allocator get_default_allocator(void);

struct Allocator Allocator(
	void *data,
	struct AllocatorInterface *vtable);

void *allocator_alloc(
	struct Allocator allocator,
	size_t alignment,
	size_t size);
void *allocator_alloc_with_value(
	struct Allocator allocator,
	size_t alignment,
	size_t size,
	void *value);
void *allocator_realloc(
	struct Allocator allocator,
	void *ptr,
	size_t alignment,
	size_t new_size);
void  allocator_free(struct Allocator allocator, void *ptr);

#ifdef MY_ALLOCATOR_IMPL
struct Allocator default_allocator_ = {0};

void set_default_allocator(struct Allocator allocator)
{
	default_allocator_ = allocator;
}

struct Allocator get_default_allocator(void)
{
	return default_allocator_;
}

struct Allocator Allocator(
	void *data,
	struct AllocatorInterface *vtable)
{
	return (struct Allocator) {
		.data = data,
		.vtable = vtable,
	};
}

void *allocator_alloc_with_value(
	struct Allocator allocator,
	size_t alignment,
	size_t size,
	void *value)
{
	void *result = allocator_alloc(allocator, alignment, size);
	if (result == NULL) return NULL;

	memcpy(result, value, size);

	return result;
}

void *allocator_alloc(
	struct Allocator allocator,
	size_t alignment,
	size_t size)
{
	assert(allocator.vtable);
	return allocator.vtable->allocate(allocator.data, alignment, size);
}

void *allocator_realloc(
	struct Allocator allocator,
	void *ptr,
	size_t alignment,
	size_t new_size)
{
	assert(allocator.vtable);
	return allocator.vtable->reallocate(allocator.data, ptr, alignment, new_size);
}

void allocator_free(
	struct Allocator allocator,
	void *ptr)
{
	assert(allocator.vtable);
	allocator.vtable->free(allocator.data, ptr);
}
#endif

#ifdef __cplusplus
}
#endif // __cplusplus

#endif // !MY_ALLOCATOR_H_
