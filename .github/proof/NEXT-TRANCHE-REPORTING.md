# Focused replay of existing next-tranche work

Source dccd239cf9223f74a1db29b2b92539b2ccb5253b (tree 11d81c510aba28b41e1821082d836ca6cb8bba64) is isolated from
`4b885ddbf7ac9f9318550e5273f146de05db0b1e` / #198. Its reference pin
is experimental. Do not merge this proof branch or use it as step 5
reference promotion; #198 and #212's actual branches are unchanged.

Previous actual focused result: 73ef7640, run 52247516047, artifact
18031556190 SHA256 1f7f3862d6038a8b0cadb3c4388338847e8f916baaeb0bf71a06a0ec8dee1020.
It had 365/367 new paired, 75/84 recorded native matches, 8 previously
unsupported cases and one real Map-return mismatch. Preserve the older 367
IDs and all 6,042 existing rows byte-for-byte; current focused selection has
483 new IDs (6,525 total). The same 84-case raw native receipt must contain
no differences, no new unsupported IDs and the exact declared-return Map
case must pass. The exact Map test covers implicit Result wrapping, explicit
return, nested/nullable values and a wrong declared Map type. Also run the
original copied-nullable-list and edit cancellation tests on both actual tools.

One actual source-built native x86_64-musl graph plus targeted replays.
No new full matrix and no unsupported-case waivers or promotion.
Independent sys storage branches are not part of this source.
