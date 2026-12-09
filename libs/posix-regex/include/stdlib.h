#ifndef BPOZ_POSIX_REGEX_STDLIB_H
#define BPOZ_POSIX_REGEX_STDLIB_H

#include <stddef.h>

#define malloc xsh_musl_malloc
#define calloc xsh_musl_calloc
#define realloc xsh_musl_realloc
#define free xsh_musl_free
#define qsort xsh_musl_qsort

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *pointer, size_t size);
void free(void *pointer);
void qsort(void *base, size_t count, size_t width,
    int (*compare)(const void *, const void *));

#endif
