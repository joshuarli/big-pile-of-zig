# Anchor refinement: assertion-local capture tags

In the preceding rejected prototype, nullable anchor paths got correct
whole matches but false participating captures. This additional patch
places pending start tags inside assertion paths before a later literal
can share them with an anchor-skipping path.

Apply `assertion-start-tag.patch` after the previous directory's
`guarded-nullable-rejected.patch` in an isolated copy of staged counted
candidate 3823a6c6940495ba00265ba901d395484b787a39. Use the same pinned
Zig 0.17.1 Linux x86-64 static-musl probe procedure as the original
receipt. The final `regcomp.c` SHA-256 is
8dbf37e9a0204477e03123fd92c9185c315c76a5cbdc9cb62cfc65f3cf072547;
`regexec.c` and `tre.h` retain the preceding prototype's hashes.
The actual static probe SHA-256 is
e054a2f8f9c08ebf4b4aad2555ab414ce86cfb902cc880a9d55a1817baffe07c.

The new static probe matched all 15,488 independent whole-span rows
and all 20 directed capture expectations. The prior counted donor
and the whole-span-only prototype each matched only eight of those
20 capture expectations. The additional directed table preserves the
valid empty capture and the missing capture cases separately, includes
last-iteration controls, and executes the backtracking matcher on
actual BRE backreferences with nonempty captured input. In particular,
`\(^\)\{0,1\}\(a\)b\2` on `xaba` matches [1,4); the skipped
anchor capture is absent while the second capture is [1,2).

Do not interpret odd ERE backref lines in the earlier GNU table as a
new TRE bug: this donor only recognizes these backreferences in BRE,
while GNU extends ERE. The three actual backtracking checks are in
`directed-captures.py`, which can be replayed as follows:

```sh
LC_ALL=C python3 -I directed-captures.py "$probe_directory" "$probe_name"
```

The 22,594 earlier counted/control rows have no new disagreement
against GNU; existing diagnostic and one unrelated subcapture
observations remain. Five earlier whole-span anchor failures are now
repaired. Whole-span, counted, and constructive outputs are exactly
byte-identical to the preceding architecture prototype, with respective
SHA-256 hashes 5e9e7d2fc7bca7c05b14cd2772107aab0b9735b46828646d5fafc3c4111d1a9d,
d18a7e8b5e576bbd28e1d1a4d5879d3fafb48ae8a97c3dd8f4fcda40d6615af4,
and 5d82cbf0d94aa690f370049094c8094a7b90c295b2cfa1c5b781b8c9258a97b7.
The test host probe increased from 72,984 bytes (counted v2) to
73,736 bytes; this is not a production binary or runtime resource
qualification.

This is isolated evidence, not authorization to promote the switch.
Independently review compile and runtime costs and broader mixed
capture/repetition/word-boundary behavior before opening an integration
candidate. No Rust or ZXSH product was built with the patch, no
POSIX reference was refreshed, and no native macOS run was performed.
