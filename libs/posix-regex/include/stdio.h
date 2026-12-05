#ifndef BPOZ_POSIX_REGEX_STDIO_H
#define BPOZ_POSIX_REGEX_STDIO_H

#include <stddef.h>

#define snprintf xsh_musl_snprintf

int snprintf(char *buffer, size_t size, const char *format, const char *value);

#endif
