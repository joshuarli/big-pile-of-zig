#include <limits.h>
#include "proof_provider.h"
int proof_provider_sum(proof_record input) { return input.tag + input.value + (int)input.offset; }
size_t proof_provider_size(void) { return sizeof(proof_record); }
size_t proof_provider_offset(void) { return offsetof(proof_record, offset); }
int proof_provider_char_signed(void) { return CHAR_MIN < 0; }
