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

## Final artifact-only replay 52441986589: HOLD_NOISE, no promotion

Exact corrective driver `7d87209b63030787a196357d8a772c96b8487483`,
[run 52441986589](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52441986589).
Downloaded the original authenticated baseline and actual OPT binary ZIPs,
plus failed control receipts; no rebuild. Deployed each binary by hardlink
under one shared literal executable path outside timed interval. All 20
control pairs (40 observations) now match raw status/stdout/stderr exactly,
including captured mutation, uninitialized read, owned-value replacement,
alias/resource scope, overflow, deadline and TERM. No normalization,
waiver or altered case. Actual candidate product ZIP hash and all three
executable hashes independently reverified.

Replay artifact #18112211327: 24,138,586 bytes, 365 members, CRC and SHA-256
`d365d120ca45ff55b85466fcb6df506e7d9c2d07338b11ace5af3228bb440450` verified.
The native runner's pinned CPU3 was 99.667% idle before timing (three other
CPUs available, loadavg 2.42/1.02/0.39), no recorded steal. All 72 timed
observations are retained and wire-correct. Independently checked individual
CPU/status/source/input/output receipts and the exact 4 mixed AB/BA, 4 AA,
4 BB pairs per case; recomputed noise admission and medians.

| 262,144-item workload | OPT/baseline median CPU | mixed min–max | max same-arm noise | decision |
| --- | ---: | --- | ---: | --- |
| byte-at | 0.977850 | 0.941501–1.017429 | 2.566% | admitted but no robust gain |
| byte iteration | 0.979743 | 0.966204–0.990986 | 21.205% | inadmissible noise |
| range-sum | 0.963215 | 0.949711–0.990587 | 4.961% | admitted but no robust gain |

The fixed 5% noise bound rejects byte iteration. Neither admitted case
has every candidate/baseline pair faster than its same-arm noise bound.
Mixed ratios (full observed order):
- byte-at: 0.977002, 1.017429, 0.941501, 0.978697.
- byte-iter: 0.986046, 0.990986, 0.973441, 0.966204.
- range-sum: 0.970012, 0.949711, 0.990587, 0.956419.

**Stop experiment, hold candidate.** Do not retry for a better noise result,
merge this source, attribute the historical speed deficit to primitive store
alone or claim a speedup. The correction established real behavioral parity
with strict raw outputs, not a robust performance effect. Preserve exact
source, artifacts and negative evidence. Native host was an isolated
hosted VM, not independent deployment hardware.
