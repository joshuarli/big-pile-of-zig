# BPOZ-291/302 checker-only nested reveal preparation

Source checkpoint for experimental b293 reference only, based on diagnostic
candidate 5ede56077bb4ad90232b7aa54f4775842647c6e4 (tree d5a3d6c3f37fd27343eae4118609bed160ac7480). It does not change canonical pins,
ratchets, checker, lowerer, verifier, evaluator or runtime admission.

Actual original test source `tests/xsh/tooling-check.xsh` at b293 Git blob
37e897603c9a7b243e434b5716482c837a781696. Rust `crates/xsht/src/cli/check.rs` blob
3e3e48487a257be361993dab75882320a97b7318 explicitly reports no reveal
observations after an independent checker failure, produces reveal
observations as stderr text before lowering diagnostics (also in JSON
mode), and suppresses them on a failed annotation attempt.

## Actual paired evidence

192 actual syntax-only checker invocations on the two pinned Rust XSHT
products and the fresh verified 5ede diagnostic native zxsht. All sources,
argv, statuses, outputs and raw output hashes, post-command source bytes
and product SHA-256 receipts are embedded in the archived JSON; only
isolated scratch files were touched and no script was executed.

- oracle.json: 126 commands (14 fixtures × text/JSON/annotation × 3
  products), SHA-256 23ebf592ae11330b6751115030ed56d0ae8ff78193099d08ae4f6d48d79afd3e,
  blob b8bf978f7a7cab6582a6ecce81291dfc14bf3f08.
- span-oracle.json: 45 commands, SHA-256
  7ad7156955ecfaa36187c46e09c1a9fa9a0414fc05f886ac81ff0b771071537e,
  blob c37808073799d60c0853582a558049ad4676ba6e.
- order-oracle.json: 18 commands, SHA-256
  88e40e27cccb3a9126f5a44ef78b7c0744935cc62a5aea97b2f8312bcc9d4ab9,
  blob cfa2fea3b11de8d56b1291ccfbc1f6a73ecbc69f.
- top-order-oracle.json: 3 commands, SHA-256
  788335ac9fb6dded86d9c0f31c2afbfa7b8d3e5dc8fab3559abbdfcd7ecc3c8a,
  blob e7650d69c9c9b5e89e437e09eada9f2b1ee3ba08.

Published b293 xsht SHA-256 8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7;
canonical 6aa5 xsht 0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab;
fresh diagnostic 5ede zxsht 63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e.
Fresh diagnostic bytes differ from historical candidate-second; never
treat this as ratchet qualification.

The old native candidate accepts nested reveal blocks/procedures/imports,
initializers, function defaults and dead branches which both reference
products reject. In JSON mode it also mistakes successful type observations
for stdout diagnostics. Checker failures (arity/type mismatch/imported
module top-level) keep their own diagnostic and suppress type observations.
On an unrelated true lowering error, both references retain otherwise
successful checker observations; annotation failure suppresses them and
does not alter source.

**Pin divergence:** b293 improved compact.indexed-build with a nested
checker-only diagnostic, actual secondary call span, and original reason
note. 6aa5 retains the historical bare preparation message. The unrelated
record contract witness has different real verifier reasons between the
two Rust products; the old native emits the 6aa5 reason. This checkpoint
targets b293 improved presentation only. It preserves a genuine native
lowering error and never replaces its reason with a guessed b293 string.

## Source design

The new nested_reveal leaf owns only diagnostic selection from actual
checked reveal IDs/call and argument spans, actual parsed statement
containment, and actual source file ranges. Root standalone direct calls
(also parenthesized) exempt their entire statement, even checked nested
reveal arguments, as both references do. Function failure precedes
top-level failure, root module declaration order precedes imported module
for blocker selection, last checked site in first failing function and
first checked site in first top-level statement are distinct observed
selection rules. Notes follow dependency check order, functions before
top-level statements, preserving actual checked call order within the
statement. Source.statementExtent handles written newline/semicolon/
comment boundary for ordinary statements; compound blocks use exact AST
span. No token search of comments or strings.

The zxsh adapter runs only for successful .check facts with actual reveals:
retain observations on an unrelated real lower.reported failure, keep the
actual verifier intact, and only reject nested directives after successful
normal lower+verify. The main_xsht adapter sends reveal notes to stderr
even in JSON mode, leaves machine error rows alone, suppresses notes on
failed annotation, and reports the real lower stage reached. The three
source files are an isolated stage: no config, coverage, worker, parser
or checker hunks. Existing check prep cache is disabled by purpose.

Known additional boundary: the pre-existing Source.position()/jsonSpan
behavior at a multi-file EOF with final newline may need separate fix for
an exact imported initializer JSON endpoint. The original imported
procedure is not that boundary. Do not pretend full machine parity.
Actual verifier failure returned as error.VerificationFailed remains a
separate existing path; it is not reclassified as a reveal failure.

Three AST-only focused groups and eight full preparation source assertions
are committed; none has executed on this candidate yet. Exact native
focused leaf, syntax checks, full app paired replay, timing-independent
diagnostic parity and original test qualification remain outstanding.
No production or release claim.

## Actual focused native qualification

Pinned Zig 0.17.1 Linux x86-64 musl payload SHA-256
aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051.
Initial exact leaf 8ba5cf3e5e4df1467e421e2f5afd20afd3d423cb failed
compilation with usize→u32 callee bound; initial zxsh adapter
d271a20d5fcad3291a06d88443c8ee9769a85eb4 also failed ast-check
on an unnecessary else-for semicolon. Corrected both explicitly.

Exact final leaf c9d84339084e7d7b21fa79016db2496528b30cea
passed `zig test nested_reveal.zig -O ReleaseSafe -target x86_64-linux-musl`
using isolated caches, SHA-256 of actual log
b7fa1f82b0ded7aa68becdd2cbc8fb04478dfe5a3309c9f9cb1e236da8e00ef6:

```
1/5 nested_reveal.test.top-level expression exemption follows checked root identity, not inner spelling...OK
2/5 nested_reveal.test.functions precede top statements and last failing function site is selected...OK
3/5 nested_reveal.test.binding extent uses written terminator without eating the following statement...OK
4/5 nested_reveal.test.dependency observation order does not displace entry blocker priority...OK
5/5 source.test.scalar offsets agree with decoding from either end...OK
All 5 tests passed.
```

Exact leaf ast-check/fmt 0. The corrected zxsh adapter
0632e8c9343b2e084deb501ec8b0d7b834baa144 passed pinned ast-check;
exact formatter output 66e01174d20d0659d241ecade63c2c9d7e8628c0
is committed (one field-list whitespace change). The main_xsht adapter
e631375ac2f337b5f71d9979d7a2dfc206983460 passed pinned ast-check.
Its formatter drift is pre-existing backing-int and other unrelated
hunks, left intentionally untouched. No integrated application or
full prep/CLI oracle assertions have been run on this source.
