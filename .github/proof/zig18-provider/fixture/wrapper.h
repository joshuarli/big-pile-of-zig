#include <proof_provider.h>
#ifndef PROOF_FACTOR
#error missing required translation macro
#endif
static inline unsigned proof_scaled(unsigned n) { return n * PROOF_FACTOR; }
static inline unsigned proof_swapped(unsigned n) { return __builtin_bswap32(n); }
