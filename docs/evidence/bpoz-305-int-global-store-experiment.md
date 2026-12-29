# BPOZ-305 integer global-store experiment

**Exploratory source-only experiment, not canonical ZXSH promotion.** The prior
counter proof's actual negative and valid partial observations are retained at
[f61b4b76](https://github.com/joshuarli/big-pile-of-zig/commit/f61b4b7683496901a75819090ffe3cbeebb437f0).
The corrected OFF/ON section and coverage proof
[52439429593](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52439429593)
is entirely separate. This experiment does not use instrumented products.

The only source edit is [15d6fffc](https://github.com/joshuarli/big-pile-of-zig/commit/15d6fffc1c07b7c3c2c99789b45750f013c8fd73)
(tree `cbfa79a856f2932a8701888ca6072358c64bf661`, eval blob
`dbfa23180d6593ea7beb00ca528654b94897c42b`) on exact frozen
`8dbf435a7395f410bd80535aa3b8144b60ff22da`: the store_global implementation
directly overwrites only when incoming Slot is Int and previous Slot is Int or
none. The parallel captured-write guard and initialized flag remain; all
other value combinations use precisely the original outer assignment,
host transfer, share, store/release path. Neither Int nor none can contain
a carried resource or own a reference. No opcode, semantic checkpoint,
deadline, trace or resource lifecycle change. This is a bounded test of
generic store cost (measured occurrences 2/item in indexed byte loop and
1/item in direct byte/range loops), not a claim that it dominates CPU.

[Run 52439957370](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52439957370)
is activated at exact driver `83ed1c5d270df9686149b1d19dd7040f7057d3ed`.
Reuse authenticated baseline archive 18027959571, reference archive
17962940897, exact static musl native x86_64 ReleaseSafe graph build with
native-tests and controlled baseline source stamp; compile candidate once.
Both products' three binaries verified before and after the proof.

Require actual matching baseline and candidate control behavior before timing,
including previous owning/non-Int values, initialization, alias, resource
scope, captured parallel mutation, arithmetic overflow, deadline/TERM, and
three byte iteration/indexed/range sizes. Retain each control even when
unexpected; any mismatch or inadmissible expected test holds timing.
When native runner CPU is initially >=90% idle with no steal, pin one
CPU and run fixed seed 30520261229: four balanced AB/BA pairs, four baseline
A/A and four opt B/B pairs for each 262,144-item witness. Report measured
child CPU (wait4), raw statuses/streams/digests, actual pair order and raw
same-arm controls; maximum same-arm noise <=5% and no CPU steal required
to admit a case. Never retry or exclude noisy samples. Improvement is only
supported if every mixed candidate/baseline ratio beats the corresponding
noise bound. No claimed independently quiet/deployment-hardware or
shipping-product qualification from an isolated hosted VM. No main,
canonical reference or downstream caller changes.

## Run 52439957370: built, held for comparison-envelope defect

Native baseline and candidate ABI checks succeeded; actual candidate build
status 0, exact eval blob/tree/controlled stamp and receipt verified.
All 20 control pairs satisfy individual expected status/output contracts.
18 pairs are byte-exact. Overflow and captured par-map assignment both
return 3 as required, have identical error code, message, source span/caret
and (for parallel) item 0; their stderr differs only on the literal line
`executable: /srv/bpoz-q/evidence/products/{baseline|opt}/bin/zxsh`.
This is a harness envelope difference, not evidence of a semantic
difference. The exact raw-wire gate correctly refused comparison; **no
timing ran**. Preserve both raw outcomes rather than normalize or waive
the failed gate.

Independent artifact CRC/SHA and raw stream/receipt verification:
- Receipt ZIP #18111132194, 44,120 bytes, 162 members, SHA-256
  `6da5459c4bb65600fa5a2306db8aa1073a68c8be0264798c4bb87bde84ef07b1`.
- Exact retained OPT products ZIP #18110987486, 53,555,399 bytes, SHA-256
  `e3b77ebbb6078192df1103888206c19e3c6e3e613cc0d9f61ef183b24be5922f`.
  Candidate executable SHA: `243531b8eee33a8d964fdce5f84fabc92215c818b2e901f55963eac5426a68bf`;
  zxsht `e91e24698fe5ee376821b1f4d1cc219b0ddb834d161ad15722db069102d4a067`;
  helper `9260da7ad67f37372f353c6f6bd862ea98639eed0d60a60097d3cba3137a4e27`.

One corrective replay can run the same actual binaries under a shared exact
literal executable path via hardlink (outside measured interval), not
normalize any emitted bytes. No rebuild, no additional source change, no
relaxed semantic contract, no timing until all raw comparison controls pass.
