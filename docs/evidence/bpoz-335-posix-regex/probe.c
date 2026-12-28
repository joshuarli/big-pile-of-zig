#include <stdio.h>
#include <stdlib.h>
#include <regex.h>

static int unhex(char *s) {
    if (s[0] == '-' && s[1] == 0) { s[0] = 0; return 1; }
    size_t n = strlen(s);
    if (n % 2) return 0;
    for (size_t i = 0; i < n; i += 2) {
        unsigned v;
        if (sscanf(s + i, "%2x", &v) != 1 || v == 0) return 0;
        s[i / 2] = (char)v;
    }
    s[n / 2] = 0;
    return 1;
}

int main(void) {
    char line[8192];
    while (fgets(line, sizeof(line), stdin)) {
        char pat[3072], input[3072];
        int flags, eflags, count;
        if (sscanf(line, "%d %d %d %3071s %3071s", &flags, &eflags, &count, pat, input) != 5
            || count < 0 || count > 4 || !unhex(pat) || !unhex(input))
            return 2;
        regex_t re;
        regmatch_t slots[4];
        int rc = regcomp(&re, pat, flags);
        if (rc) { printf("c%d\n", rc); continue; }
        rc = regexec(&re, input, (size_t)count, slots, eflags);
        printf("r%d", rc);
        if (!rc && !(flags & REG_NOSUB))
            for (int i = 0; i < count; ++i)
                printf(" %td:%td", slots[i].rm_so, slots[i].rm_eo);
        putchar('\n');
        regfree(&re);
    }
    return 0;
}
