# BPOZ-335: post-b293 donor hold

Scope: exact current BPOZ main `82845e2bf9b63fd67ae684742c02b0fafcb81323`, canonical reference
`b29303014216eda9e3ec3625f37d1b89d9003c34`, source-built Rust XSH
reference from [run 52469911000, artifact 18125401717](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52469911000/artifacts/18125401717).
The ZIP SHA-256 `2f13b34dcf1bde1af7b8847fae811f45db8da4f08d63b9bde83bebcc4b9b0039`
and all member CRCs were independently verified. The extracted xsh is the
agreed native static PIE Linux x86-64 musl product,
SHA-256 `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc`.
GNU oracle is native host glibc 2.41, LC_ALL=C, not musl or the production matcher.

All nine BPOZ donor blobs are **identical** to current XSH master
`866a71b5236e0be59e059eba16abb8e79a5d4c27` and the earlier focused
[probe basis](https://github.com/joshuarli/big-pile-of-zig/blob/2f935fc61ec20d51976a86a6d3f9a390ec4eec2b/docs/evidence/bpoz-335-posix-regex/source-basis.txt).
The newly promoted b293 reference differs in locale.c, regexec.c and shim.h,
but shares the faulty regcomp.c. These are revision-specific receipts and
not an inference that all three executables behave identically.

| Donor path | BPOZ / current XSH master Git blob | Canonical b293 blob |
| --- | --- | --- |
| locale.c | `a7cefe9188a40633eeb5c6e0ef7ef4087ba04e9b` | `7e8a00ff896f7c7d24ddb5ec88c946c05f33ef5b` |
| locale_impl.h | `1011ffbbe8f0464a224a3e56e8a8f190530db946` | same |
| regcomp.c | `fb24556ebe12e33cd07d86a7953e2ce30f45c3b7` | same |
| regerror.c | `5b347cc73c7351b72ec40efa4901818751da7019` | same |
| regex.h | `acbaaf91ac46aff86d7f9760e1319da030889d3f` | same |
| regexec.c | `92955f633811b1dd80d63452554c8b7dad0738b2` | `253b0e1495601567cca31ea27dceca744fcdbfcb` |
| shim.h | `d62c0906538022cb0ad82380375b0640f3839850` | `cb27a50e9f0a16b2de5e302dd39a69a65d5cb0ba` |
| tre-mem.c | `86f809d45564ee3190be8d65aac328f97f2882b4` | same |
| tre.h | `9aae851f617af2a577499ed554e3d43ed83764e4` | same |

## Fresh bounded witnesses

The three required ticket rows still disagree:

| Pattern and input | GNU oracle | Actual source-built b293 |
| --- | --- | --- |
| `x(^)*` in `x` | full [0,1) | none |
| `($|.*)^` in `ba` | full [0,0), capture [0,0) | none |
| `((b{2})?.){2}.` in `abbb` | full [0,3), capture 1 [1,2) | full [0,4), capture 1 [1,3) |
| `(^)?a` in `ba` | full [1,2), capture absent | none |
| `(^)?a` in `a` | full [0,1), capture [0,0) | same |
| `a(^)+` in `a` | none | same |
| `((a{2}b{0})?c){2}d` in `aacd` | none | same |
| optional GNU word boundary in `xa` | full [1,2), capture absent | explicit unsupported |
| BRE absent optional capture backreference in `b` | none | full [0,1), capture absent |
| BRE participating empty capture in `b` | full [0,1), capture [0,0) | same |

These ten rows are diagnostic correctness controls, not the 100,000-input
acceptance corpus or performance proof. The unsupported GNU extension is
separate from a portable POSIX mismatch.

## Dependency and disposition

XSH [#1727](https://github.com/laputa-systems/xsh/pull/1727) is still
draft/open at `e4fbdb8ff68b3b7697396f6043442682a757226e` and reported
unmergeable when checked. Its regcomp.c is unchanged; regexec.c changes
word-boundary behavior. The detached counted/anchor/guard XSH candidate
`5630bda0ea99660caf199140c8f56efaabba9d99` has three changed donor blobs
(regcomp.c `712cccf8b4a94c880fe5b8abb16a860fb8b8940d`, regexec.c
`ccac5333ec22e860905431d78a9b10c67d1de6a1`, tre.h
`145df31567b4c7cd9d2944f8a1c1680c19247a9a`). The earlier
[exact staged evidence](https://github.com/joshuarli/big-pile-of-zig/blob/a95565d1b5297bb4cdc3ce890adb1390e4facf91/docs/evidence/bpoz-335-posix-regex/offset-1727-v2.md)
remains compelling at donor level, not full XSH product qualification
or canonical policy. The source owner must reconcile and independently
qualify the shared donor first. Import its reviewed coherent donor delta
into BPOZ, qualify full captures and the named 100,000-input ReleaseSafe
fuzz gate, and preserve the protected XSH reference. No BPOZ matcher
change or new XSH owner lane is proposed now. BPOZ-335 remains open.

## Reproducible ten-row controls

The exact source and output hashes below record the fresh local comparison.
Execute the named source-built xsh artifact (not a guessed PATH release):

```xsh
let rows = [
  {id: "anchor-star", pattern: "x(^)*", input: b"x", extended: true, offset: 0},
  {id: "nullable-alt", pattern: "($|.*)^", input: b"ba", extended: true, offset: 0},
  {id: "counted-repeat", pattern: "((b{2})?.){2}.", input: b"abbb", extended: true, offset: 0},
  {id: "optional-unsatisfied", pattern: "(^)?a", input: b"ba", extended: true, offset: 0},
  {id: "optional-satisfied", pattern: "(^)?a", input: b"a", extended: true, offset: 0},
  {id: "mandatory-anchor", pattern: "a(^)+", input: b"a", extended: true, offset: 0},
  {id: "zero-repeat-hole", pattern: "((a{2}b{0})?c){2}d", input: b"aacd", extended: true, offset: 0},
  {id: "word-anchor", pattern: "(\\b)?a", input: b"xa", extended: true, offset: 0},
  {id: "absent-bre", pattern: "\\(a\\)\\{0,1\\}b\\1", input: b"b", extended: false, offset: 0},
  {id: "empty-bre", pattern: "\\(a*\\)b\\1", input: b"b", extended: false, offset: 0},
]
for row in rows {
  match regex.captures_bytes(row.pattern, row.input, extended: row.extended, offset: row.offset) {
    Ok(spans) => print json.encode({id: row.id, spans: spans})?
    Err(problem) => print json.encode({id: row.id, error: problem.message})?
  }
}
```

GNU comparison (host `cc -std=c11 -Wall -Wextra gnu.c -o gnu`, then
`LC_ALL=C ./gnu`):

```c
#include <stdio.h>
#include <regex.h>
int main(void) {
  struct row {const char *id, *pattern, *input; int extended;} rows[] = {
    {"anchor-star", "x(^)*", "x", 1},
    {"nullable-alt", "($|.*)^", "ba", 1},
    {"counted-repeat", "((b{2})?.){2}.", "abbb", 1},
    {"optional-unsatisfied", "(^)?a", "ba", 1},
    {"optional-satisfied", "(^)?a", "a", 1},
    {"mandatory-anchor", "a(^)+", "a", 1},
    {"zero-repeat-hole", "((a{2}b{0})?c){2}d", "aacd", 1},
    {"word-anchor", "(\\b)?a", "xa", 1},
    {"absent-bre", "\\(a\\)\\{0,1\\}b\\1", "b", 0},
    {"empty-bre", "\\(a*\\)b\\1", "b", 0},
  };
  for (unsigned i=0;i<sizeof rows/sizeof rows[0];i++) {
    struct row *r=&rows[i]; regex_t rx; regmatch_t spans[10];
    int rc=regcomp(&rx,r->pattern,r->extended?REG_EXTENDED:0);
    if (rc) {printf("%s c%d\n",r->id,rc); continue;}
    rc=regexec(&rx,r->input,10,spans,0);
    printf("%s r%d",r->id,rc);
    if (!rc) for (unsigned j=0;j<10;j++) printf(" %d:%d",spans[j].rm_so,spans[j].rm_eo);
    printf("\n"); regfree(&rx);
  }
  return 0;
}
```

Exact typed b293 output (SHA-256
`8b90c14f7a87f818adaa50edf27f786e620877107e5e809080280936666141b4`):

```jsonl
{"id":"anchor-star","spans":[]}
{"id":"nullable-alt","spans":[]}
{"id":"counted-repeat","spans":[{"end":4,"start":0},{"end":3,"start":1},null,null,null,null,null,null,null,null]}
{"id":"optional-unsatisfied","spans":[]}
{"id":"optional-satisfied","spans":[{"end":1,"start":0},{"end":0,"start":0},null,null,null,null,null,null,null,null]}
{"id":"mandatory-anchor","spans":[]}
{"id":"zero-repeat-hole","spans":[]}
{"error":"GNU word-boundary regex escapes are unsupported by the POSIX byte matcher","id":"word-anchor"}
{"id":"absent-bre","spans":[{"end":1,"start":0},null,null,null,null,null,null,null,null,null]}
{"id":"empty-bre","spans":[{"end":1,"start":0},{"end":0,"start":0},null,null,null,null,null,null,null,null]}
```

GNU output (SHA-256
`0f8bbefdeb16205a5419c6c04e882f906776baad5a7093275ab159dd62f600d9`):

```text
anchor-star r0 0:1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
nullable-alt r0 0:0 0:0 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
counted-repeat r0 0:3 1:2 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
optional-unsatisfied r0 1:2 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
optional-satisfied r0 0:1 0:0 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
mandatory-anchor r1
zero-repeat-hole r1
word-anchor r0 1:2 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
absent-bre r1
empty-bre r0 0:1 0:0 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1 -1:-1
```

## Current donor recheck (2026-12-29)

Read-only Git object recheck on BPOZ main `44b0297e52d57ae644a6d5c0f3ca8c832d8e1a53` and XSH
master `7b8199fdc71fd9fe11c1655fe130cc98cee2700f`. All nine file blobs remain exactly
the BPOZ / XSH master column above. The canonical b293 tree retains the
same distinct three blobs as the prior table. No new binary run is
claimed: the prior measured comparison remains the exact source-built
b293 receipt, and the current source comparison does not infer executable
equivalence.

XSH #1727 is still open, draft and unmerged at the same exact head
`e4fbdb8ff68b3b7697396f6043442682a757226e`. GitHub currently reports
`mergeable=true`, `mergeable_state=behind`; this supersedes only the
earlier transient mergeability observation, not the technical blocker.
Its actual matcher-file delta relative to current XSH master is exactly:

| Donor file | Current master / BPOZ | #1727 |
| --- | --- | --- |
| regex.h | `acbaaf91ac46aff86d7f9760e1319da030889d3f` | `23bae4fe90a5aed5a7cc12d469cd628cd70d7e06` |
| regexec.c | `92955f633811b1dd80d63452554c8b7dad0738b2` | `3c8a772aca51021235133d972b3c0c9a1f4860a8` |

The counted-repeat and nullable-anchor control path is unchanged in
`regcomp.c` and `tre.h` in all three current donor trees. The separate
shared candidate `5630bda0ea99660caf199140c8f56efaabba9d99` remains staged
with the prior source-bound offset/BRE proof; the earlier counted v2
22,594-row GNU comparison fixed 238 differences and introduced none.
Neither proof establishes an integrated XSH wrapper, production binary
or 100,000-input BPOZ ReleaseSafe acceptance.

The next dependency is still the source owner's integrated corrected
donor (including word-boundary reconciliation, absent-capture guards and
nullable/count-repeat controls). Do not duplicate the donor in BPOZ,
change the canonical reference, rerun unchanged qualification, or close
BPOZ-335. Once the exact corrected donor is qualified, import its coherent
delta and run the three ticket witnesses, capture/offset/BRE controls
and the required 100,000-input ReleaseSafe fuzz gate. Preserve the
existing protected reference contract.


## Current exact source audit (2026-12-30)

Read-only recheck (no new build or native run):
BPOZ main `c9e95c213b86a92c36691a361ddb84b65c8ce99d` tree
`0fff2a28452e7b263d7a99acf29626fb9065bf92`;
XSH master `c557deb03e9711a12208d1da185b9ec2a5cc8d28` tree
`82689a143ca285ee304a9fd35433b8c6217cffde`.
All nine donor files were individually fetched by exact revision:
each of the earlier table's BPOZ/master and b293 blobs remains identical.
BPOZ `apps/zxsh/compat/pins.json` blob
`dcb2d3b7fc2ed91420ec5b86460fa9c1ed54548f` retains target
`b29303014216eda9e3ec3625f37d1b89d9003c34`; no reference promotion.

XSH #1727 is open, draft, unmerged, mergeable=true, mergeable_state=behind,
head `e4fbdb8ff68b3b7697396f6043442682a757226e` (unchanged), API base
`68e80f1e6d63f8fc3ea953cc795dd89a654397e9`. Among nine donor files,
only regex.h `23bae4fe90a5aed5a7cc12d469cd628cd70d7e06` and regexec.c
`3c8a772aca51021235133d972b3c0c9a1f4860a8` differ from current master.
regcomp.c `fb24556ebe12e33cd07d86a7953e2ce30f45c3b7` and tre.h
`9aae851f617af2a577499ed554e3d43ed83764e4` remain unchanged; PR #1727
does not address counted repeats or nullable-anchor compilation.

Detached exact combined source `5630bda0ea99660caf199140c8f56efaabba9d99`
tree `1a22f4618526c4406d63d6f14cfc09079aaedcde` retains the above
regex.h and corrected regcomp.c `712cccf8b4a94c880fe5b8abb16a860fb8b8940d`,
regexec.c `ccac5333ec22e860905431d78a9b10c67d1de6a1`, tre.h
`145df31567b4c7cd9d2944f8a1c1680c19247a9a`; all other donor blobs
remain same as current master. Prior exact offset/BRE proof at
`a95565d1b5297bb4cdc3ce890adb1390e4facf91` remains source-relevant
(23,886 whole spans of 23,904 rows, 18 directed capture controls with
zero independent-model discrepancies and two unchanged GNU capture
preference differences; 22,594 counted comparisons, no introduced
discrepancy, four acknowledged older diagnostic/capacity/parent-local
differences; 15,488 anchor endpoint controls, zero model mismatch,
557 GNU/model disputes explicitly separate; seven required BRE controls).
This evidence is donor-level, not current full XSH or ZXSH qualification.

### Protected b293 dialect compatibility is load-bearing

The exact b293 test source `tests/xsh/stdlib/regex.xsh` blob
`24bb4c47e9e2428cc3ae7b96fbe7884124fefc0d` contains Linux-only
`test_regex_host_byte_captures_use_host_dialect`. It asserts ten slots,
whole span [0,4) for the host-dialect word-boundary pattern, and error kind
regex-match for the corresponding ordinary matcher. This exact ID is in
BPOZ current canonical b293 `apps/zxsh/compat/progress/linux-x86-64-musl/
b29303014216eda9e3ec3625f37d1b89d9003c34/passing.txt` blob
`12fca8a70d785302b1a3e73bf742afc3f8c3f9ae` (1,412,541 bytes).
It is protected; the current exact reference cannot silently acquire
the new ordinary word-boundary behavior. #1727 replaces that test with
`test_regex_word_boundaries_look_at_the_byte_before_the_offset` in blob
`f3213018d84efa1344150468abd90db2ba7292ba`. Master Rust wrapper
`src/modules/regex/posix.rs` blob `e186ad0093a406b65736cbff89a0a188fe7f05c0`
and b293 wrapper `7678c6ee39544b21c57805f1bbdcd35803d28f50` retain
host_dialect distinction. #1727 and combined candidate wrapper are
`3a73b0d66db06e8cc9e49ca0efd3aa647c13d2b2`, removing that distinction,
using NOTBOL|AFTER and keeping the preceding byte for nonzero offsets.
BPOZ's Zig wrapper `libs/posix-regex/src/root.zig` blob
`9c9aa9974425c888599e5f80d4411a4a5030c4bb` still supports the old
split: ordinary compilation rejects \b/\B/\</\>, host_dialect accepts,
captures allocates only the tail and passes NOTBOL, with no preceding
byte. Do not import or set the new AFTER flag in isolation from the
authenticated prefix allocation and offset contract.

### Remaining delivery gate and hold

The source owner first reconciles #1727, counted/nullable/backreference
fixes, and the real wrapper (same donor sources, exact native shipping
product). Required before a BPOZ import: the three original ticket
witnesses, full captures/offset/POSIX BRE cases including participating
empty vs absent groups and predecessor byte, boundary/empty/NUL behavior,
exact current tests and measured compile-growth control. Resolve source
owner/reference policy for any protected dialect/semantic change;
preserve existing b293 test and protection in its canonical inventory.
Do not label new master semantics as current b293 parity or replace old
protected IDs without an explicit reference decision.

Expanded deterministic generator source still intact at
`dcfa9bebe30a7cf16a30059cff8c2f5759248c82` blob
`907e2e132f8a3c994d4157d0365f1e542a8ae6f0`, source-only evidence
`d2f307aab17829a215996bba1d99dd98e8e926a0`; current main fuzz blob
`15ad29bbf3ac73f37895fe05b2cb93c890e64a75` unchanged. Prior eight fixed
GNU controls and the 16,384-row independent model do not qualify the
actual Zig fuzz target. Once owner-reviewed coherent donor delta and
matching wrapper arrive, retain existing capture/anyPattern oracle,
execute normal test-unit-posix-regex and exact ReleaseSafe 100,000-input
expanded fuzz gate, including eight fixed witnesses, six format and
finite/nullable controls. Fail closed and record actual seed/denominator;
no skip, narrowed generator or canonical pin movement just for green.

No new run, implementation/typed-state edit, upstream action, owner
question, release change or ticket closure. BPOZ-335 remains an explicit
dependency and compatibility hold while independent work continues.
