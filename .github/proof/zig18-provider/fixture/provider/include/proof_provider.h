#ifndef BPOZ_PROOF_PROVIDER_H
#define BPOZ_PROOF_PROVIDER_H
#include <stdint.h>
#include <stddef.h>
typedef struct proof_record {
    unsigned char tag;
    int32_t value;
    intptr_t offset;
} proof_record;
enum proof_kind { PROOF_KIND = 17 };
int proof_provider_sum(proof_record input);
size_t proof_provider_size(void);
size_t proof_provider_offset(void);
int proof_provider_char_signed(void);
#endif
