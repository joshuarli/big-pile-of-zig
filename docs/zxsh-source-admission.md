# Scoped source admission: coordinator pilot

Status: scoped source admission pilot, not a release qualification or a GitHub status.
This is the first concrete implementation of the source-only integration
proposal, deliberately scoped to BPOZ-287 / PR #253. Keep this separate from
the strict native release driver. No CI activation or ruleset change.

`scripts/zxsh-source-admission.xsh` is a read-only coordinator command.
Run the trusted reviewed copy, using pinned Rust XSH, **outside** the
candidate checkout. The caller supplies the reviewed contract for the exact
base/head/prospective merge tree, not a candidate-authored contract or a PR
description. The contract selects the original raw-red source proof and
corrected independent replay, artifact SHA-256s, exact ordinary CI and Fleet
run/workflow/job identities, the source scope, and the current winning Fleet
claim. The unmodified original archive remains authoritative raw evidence;
the reviewed replay is a separate witness.

Inputs in a private coordinator directory:

- `scope.json`, `frozen-tests.tsv`, `frozen-passing.txt`, `focused.json`
  (the frozen focused receipt), and the independently reviewed `reviewer.py`
  pinned by Git blob and SHA-256. This checker does **not** execute candidate
  code or re-execute the replay; independently execute the pinned replay first.
- `review.json` and `extra.json`: locally independently generated review
  and the separate nine extra controls; their SHA-256s must match the trusted
  contract and the authenticated hosted replay archive's receipts.
- The two retained original and corrected hosted artifact ZIPs, named in the
  contract. Check actual API metadata and bytes, including the hosted
  identity tying the corrected review to the exact original run/job/artifact.
- A new, empty receipt directory. The command retains actual API receipts
  and hashes / checkout witnesses for the product-test job logs, not bulk
  logs. Classifier and aggregation jobs still require exact green identities.
- A coordinator-owned lease JSON file of schema
  `bpoz.source-coordinator-lease.v1` with the approval identifier, exact
  base/head, absolute path of the already-held local exclusive lock and UTC
  expiry. Hold the lock in the parent process across admission and the
  separate ordered merge operation. The read-only child probes that lock;
  it is not a second Fleet claim and cannot prove that the caller owns the
  lock or prevent all independent external writers. The sole coordinator
  remains responsible for exclusive integration and immediate final recheck.

Invocation:

```
xsh scripts/zxsh-source-admission.xsh -- contract.json inputs receipts /path/to/gh /path/to/pinned/fleet lease.json
```

Only authenticated official read APIs, the existing read-only Fleet claim-show
operation, hash/JSON validation and local evidence outputs are used. The
checker requires a current winning claim with all-page comment verification,
the exact nullable branch and summary from the winning claim, the existing claimed label, unchanged strict Fleet policy ruleset/App, and
the exact current synthetic PR merge parentage/tree and changed leaf set.
Both original failure and corrected successful replay must be authenticated.
The exact reviewed result must be 276 scoped native IDs, 231 protected,
39 shared unsupported and 6 shared differing, no strict-release or merge
authorization, 25 original negative controls and 9 additional independently
qualified path controls. The original eight raw reasons remain in the record.

Exit 0 (`source-only-pass`) only admits this exact source integration; exit
2 or any unexpected error is a hold. A pass still reports
`strict_release_qualified:false` and `merge_authorized:false`. The coordinator
must retain the receipt, re-read the exact current base/head/merge tree under
the same lock, verify the claim again and, if all unchanged, separately make
the already-approved expected-head merge. No source checker ever calls merge,
marks a PR ready, publishes a status, modifies GitHub policy or publishes a
release. If any fact changes, discard this receipt and obtain new exact proof.

The strict release gate, canonical b293 pin, all 17,774 protected IDs and
BPOZ-342 signal/deadline hold remain unchanged.

Development verification: invoke `--self-test CONTRACT INPUT_DIR LIVE_DIR`
with the retained pilot fixtures and numeric run/job JSON. The self-test
reports 34 exact-row and mutation controls and cannot emit a live admission.
An absent corrected-replay contract must also hold before any API command.

## Trust and the next scope

The reviewed contract is coordinator input, not repository state. Keep the
actual approval reference, claimant/session identity, lease times, absolute
local paths and raw receipts in the coordinator's evidence directory; do not
commit them with this code. Public repository, issue, PR and reference
identities are deliberately explicit in this pilot.

Contract schema `bpoz.source-admission-policy.v1` has these boundaries:

- `approval`: an opaque reference to the applicable owner decision.
- `base`, `head`, `merge`, `leaves`: exact revisions, trees and changed
  leaf postimages. The merge parent pair and actual full tree delta are checked
  independently. The approved base tree binds each preimage.
- `source`, `replay`, `ci`, `fleet`: numeric run, attempt, workflow and
  job identities; independently selected driver and workflow blobs; artifact
  names, numeric IDs and immutable ZIP digests where applicable.
- `claim`: exact numeric winning comment, claimant, nullable branch and
  summary, and expiry. The Fleet command and a fresh complete comment read
  determine the live winner; the claimed label is only a mirror.
- `review`: pinned input/verifier/result digests and exact hosted replay
  marker members. These select the reviewed evidence rather than establish
  trust by themselves. The independently executed verifier and operator
  review supply that trust.

The current implementation intentionally hard-codes #253's approved proof
profile: five changed paths, 276 scoped cases, 231 protected cases, 45 shared
legacy outcomes, 25 existing and 9 narrow correction controls. It does not
authorize another PR or a different collection of failures simply because a
caller supplies a different contract. Its raw-red acceptance is particular
to the reviewed, exact #253 normalization repair, not a general allowance
for red checks.

For the next source-only gate, reuse the read-only pair/tree, workflow/job,
artifact, lease and claim machinery. Freeze and independently review the new
scope, changed leaves, frozen selected tests, required protected outcomes,
direct controls, raw and corrected verdicts and their actual verifier
contract. Then adapt only the proof-profile checks and the target PR/issue
constants, with tested negative controls for that scope. Do not reuse
#253's count or normalization receipt; do not make the scope an unchecked
generic configuration. Where the next proof already has a clean verdict,
do not manufacture a red original to fit this first pilot.

Record the actual admitted pair, authenticated receipt, expected-head merge
and resulting source revision in the existing proposal/evidence ledger. No
additional orchestration service, GitHub check publisher, release path, or
per-scope mutable state store is needed.
