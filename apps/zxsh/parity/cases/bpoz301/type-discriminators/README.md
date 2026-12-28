# BPOZ-301 independent type/value discriminators

Proof-only selection. No candidate run or production source change. Observed
candidate-second evidence 740d9ffe5b2155c60d6aba624c43b7a739c43bc7 from
5ede56077bb4ad90232b7aa54f4775842647c6e4 against b29303014216eda9e3ec3625f37d1b89d9003c34
lists two UInt record-append differences, two optional Result-context differences,
one stricter-record narrowing spurious result and a related equality difference.
Nested actual candidate diagnostics were not retained. These fixtures split
those observed IDs into deterministic controls.

The 17 exact published b293 reference runs (xsh SHA-256
`4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f`)
completed as intended: 12 success, 2 runtime constraint failures, 3 checker
refusals. Cache disabled, isolated scratch, no native compiler or performance
work. Reference runtime executable path alone is normalized in the digest
receipt. The two UInt suffix failures both retain the RHS's record mutation
`{"items":[40,50],"stamp":9} 16 0` in defer output, with the UInt error at
the respective single and multi suffix source positions. The positive cases
check basic append, self-alias and snapshots, full RHS mutation and an Int
control. A typed UInt list and untyped Int list must not compare as though
their element types were equal (separate refusal control).

Optional Result-context cases use the original target raw scripts for if, match,
return, pretyped dynamic-list, ordinary typed-list, nonoptional, scalar, and
wrong item type; the side-effectful branch prints exactly once. The record
narrowing negative uses the exact target script and must refuse at the call
after the record is overwritten with null; the positive constructs a Strict
record from the actually captured callable. Do not conclude unsoundness solely
from the observed spurious row—replay actual candidate diagnostics.

Original source blobs:
- `tests/xsh/uint-mutation.xsh` 8bf6727fc601e494d9ff28efeb7bc4a80597df94
- `tests/xsh/result-contexts.xsh` 91f72decf04eabaa64f14a6aaca6f103f0fcb8ba
- `tests/xsh/ground-producer-contracts.xsh` 77e17b9e60a3a3c9ce2c4b060a38c42544f5dcf4

No hypothesis is an implementation directive. Reproduce the candidate's first
divergence, then use these controls to distinguish mutating-place order and
UInt conversion, optional Result contextualization, and checked record
narrowing. Do not add to canonical selection until qualified.
