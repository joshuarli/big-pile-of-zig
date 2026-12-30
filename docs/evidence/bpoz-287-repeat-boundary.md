# Removed repeat: bounded head / note boundary successor

Exact source `6e4753babbfc9f82a5c643a40a41a791a169c166`, tree `cdc51ad40de8dc521eee5ad3e548636df57a079c`, parser
`a27afe26f08b135b3dacdd9b2a46485bcbc137fa`, parent9f885760. Initial source/evidence
remain preserved. Source comparison is c71 + only repeat parser and
ten appended paired fixtures. Third native named parser unit:
`removed repeat migration spans a raw multiline count token`. Existing
trim-one control adds three exact quoted count cases, original two-note
unit unchanged.

## Actual pinned reference correction

The obsolete source lookahead excludes a standalone newline token, but
one raw multiline string literal is a single lexer token and therefore
still participates in the recognized head. Actual pinned Rust b293
status2/empty stdout reports a migration diagnostic on:
```xsh
repeat r"""left(
right)""" times {}
```
The note is `write \`for _ in range(r"""left(\nright)""") {}\`` (actual
newline retained). Old781 also rejects, with unsupported message; the
initial new parser's first-physical-line slice could overrun. The
successor uses source before start from line index and the slice after
times.end through the *next* newline, bounded by current lex.limit, as
Rust does. This does not broaden source lookahead or syntax acceptance.

The reference uses **byte-level** parenthesis balancing for the
diagnostic text, including string literals. Actual quotes corroborate
that unusual contract: `("(")` and `(")")` remain wrapped, and
`("()")` strips one pair. Do not replace it with token-level parser
interpretation. It does not influence syntax recognition or execution.
Line replacement is trimmed, and a comment after the head remains in
the replacement note.

Malformed `repeat (1 +) times {}` is a real parse.expected-expression,
followed by the ordinary migration error of the next valid old repeat.
This remains an exact paired control, no acceptance or synthetic
migration diagnosis for a malformed count.

Two adjacent generic parser cases are intentionally held: ordinary
multiline parenthesized count and a comment followed by explicit newline
before completion are *not* recognized repeat heads in either old781
or Rust. Both reject with status2, empty output, but their generic parse
syntax codes differ. Do not alter the repeat lookahead or widen generic
parser scope merely to harmonize these unrelated errors. Their full raw
observations remain in the boundary receipt, not admitted as passed.

Four appended paired scripts: multiline-token-head,
quoted-unbalanced-count, malformed-count, comment-after-head. Original
six and all preexisting 6580 selection rows (including header) retained
byte-for-byte. Standalone comment case isolates the first recognized
head from the combined comment+multiline raw control. The contextual
negative shell-substitution control was byte-exact old/reference and
remains in raw calibration only, since it is unrelated.

Exact raw pinned b293/retained781 comparison of six boundary controls,
all statuses2 and empty output, receipts SHA
`12f290b41f6df684d7a60de06eb846c539711cb169c54428876bc9a83da56384`.
Actual complete new parser AST-check returned0 using Zig0.17.1 exact
compiler. No revised product linked or executed. Future combined
product admission must run **three** named parser units, ten exact
paired scripts (including full normalized-path stderr/notes), unchanged
15 native repeat tests and guards preserving ordinary names/stream.
No graph, deployment, reference or typed-state changes.
