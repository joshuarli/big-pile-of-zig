#ifndef BPOZ_POSIX_REGEX_STRING_H
#define BPOZ_POSIX_REGEX_STRING_H

#include <stddef.h>

void *memcpy(void *destination, const void *source, size_t count);
void *memmove(void *destination, const void *source, size_t count);
void *memset(void *destination, int byte, size_t count);
int memcmp(const void *left, const void *right, size_t count);
size_t strlen(const char *value);
#define strcmp xsh_musl_strcmp
#define strncmp xsh_musl_strncmp

int strcmp(const char *left, const char *right);
int strncmp(const char *left, const char *right, size_t count);

#endif
