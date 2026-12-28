# Exact #1727 offset replay: positive whole spans, new backref hold

Compiled the three exact source closures with verified Zig 0.17.1
static-musl host launcher. Probe executable SHA-256:
base 51a1c5cd337b316c5a646ca8e42f91a4a3bc6df0b47bbe0100a5859cd4e5cf94,
counted 0c701bf6884df336d42c19794cffd4eddb76b1e435868a867c36d9604a82232f,
combined 5dd1adf35d172f170bde8245cdf742505b0e8515f9460517420384985f46cece.
The input and exact output digests are in the recorded receipt.

23,886 whole-match rows: the independent finite model and GNU glibc
agree in every row; the combined correction resolves all 2,157 original
whole-span disagreements and adds none. All four direct boundary operators,
nonzero offsets (previous byte), native C-locale high bytes, casefolding,
mixed newline/anchors and no-sub runs pass in the bounded corpus.

18 directed controls: five pre-existing unambiguously wrong optional group
results fixed. Two unchanged tail-optional GNU vs requested capture preference
disagreements are deliberately not parity claims. **One new serious
regression**: BRE `\(\b\)\{0,1\}a\1` on `xa` at offset 1 rejects in
GNU and both old arms, but combined accepts [1,2) with group 1 absent.
The old donor backtracking path computes `bt_len = eo - so` despite
`so = eo = -1` for an absent group, treats it as an empty substring and
forms an invalid before-buffer pointer. The corrected nullable path makes
this latent defect observable. Do not promote combined until absent and
participating-empty backreferences are distinguished and replayed.
Prior broad counted/anchor controls still need fresh final source replay.
