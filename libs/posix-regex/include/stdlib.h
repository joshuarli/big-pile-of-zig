#ifndef BPOZ_POSIX_REGEX_STDLIB_H
#define BPOZ_POSIX_REGEX_STDLIB_H

#include <stddef.h>

void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *pointer, size_t size);
void free(void *pointer);
void qsort(void *base, size_t count, size_t width,
    int (*compare)(const void *, const void *));

#endif
