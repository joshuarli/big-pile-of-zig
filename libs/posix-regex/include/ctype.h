#ifndef BPOZ_POSIX_REGEX_CTYPE_H
#define BPOZ_POSIX_REGEX_CTYPE_H

#define islower(c) (((unsigned)(c) >= 'a') && ((unsigned)(c) <= 'z'))
#define isupper(c) (((unsigned)(c) >= 'A') && ((unsigned)(c) <= 'Z'))
#define toupper(c) (islower(c) ? ((c) - 32) : (c))
#define tolower(c) (isupper(c) ? ((c) + 32) : (c))
#define isdigit(c) (((unsigned)(c) - '0') < 10)

#endif
