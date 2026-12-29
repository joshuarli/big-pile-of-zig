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
