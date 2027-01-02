# ZXSH source-integration gate proposal

**Review only; not active policy or permission to merge.** The existing
[full integration procedure](commands.md#repomod-fleet-checks) remains in
effect until the owner explicitly approves and an independent coordinator
admits an exact source-only merge. Nothing below
authorizes a release, a pin change, or a claim of native parity.

## Decision

Allow a reviewed, bounded ZXSH change to integrate source after an
impact-specific native comparison, while retaining the entire strict
qualification for release. For this pilot, enumerate exact approved changes
and fixtures; do not infer coverage merely from filenames. Unclassified
changes stay on the current full procedure. A source-only merge does not
complete a release-dependent ticket or make its artifact eligible for Buildlib.

Today `docs/commands.md` requires two full runs of `zxsh-qualify` for every
integration batch, in addition to ordinary CI. Stock hosted execution has
not demonstrated the filesystem preconditions for four protected outcomes;
three more historical failures are in the pinned calendar applet.
[The failed pair](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52916698154)
is not a passing baseline. No other executor is assumed.

## One source check

Run an independently reviewed scope and verifier chosen by the coordinator
from an immutable reviewed revision outside the candidate.
For the pilot, use a fixed, exact manifest rather than a new selector
framework. The candidate may add regression cases but cannot make any
existing check optional or change the verifier, accepted exclusions, or
its own impact manifest. The manifest names changed paths and their old
and new blob identities, exact paired IDs, and native inventory file paths.
Reject an unlisted delta, a different base/head/tree, a changeset that
alters the pin, inventory, protection, release gates, or direct changes to
signal/deadline handling. Review shared parser/evaluator and filesystem
effects, not just the new CLI entry point.

Reuse the existing build and runner:

1. Require successful ordinary CI (including ZXSH unit and endings, neither
   skipped) and Fleet policy on the exact prospective integration tree. The
   build and comparison must not inherit a successful run from an older tree.
2. On authorized native AMD64, build clean base and candidate verification
   products once each with `./zig build zxsh-build -Dtarget=x86_64-linux-musl
   -Doptimize=ReleaseSafe -Dzxsh-native-tests=true
   -Dzxsh-source-revision=<source>`. Keep all three binaries together.
   Verify the compiler, target, executable digests, clean source/tree and
   pinned verification reference. Run both arms in the same unprivileged,
   unchanged fixture configuration, in separate scratch staging. Do not
   use a claim of full admission when checking only a bounded cohort.
3. Use `scripts/zxsh-parity-gate.sh --candidate <zxsh> --trace-tool <zxsht>
   --case <id> …` for named case contracts; require each case to match the
   retained Rust oracle, including diagnostics, exit and cleanup where
   applicable. Where the base does not stage a newly added case, use the
   exact same separately staged bytes to establish the negative control.
   Run `scripts/zxsh-parity-gate.sh --native <zxsht> --native-only
   <inventory-file> …` for the reviewed native files. The flag is a prefix,
   not proof of exact coverage. Require the flattened receipt IDs to equal
   the expected set derived from the frozen inventory (nonempty, no
   duplicate, missing, or unexpected IDs). Never use `--update-baseline`,
   `--drop`, or `--allow-check-regression`.
4. The native scorer can exit 1 for legacy nonprotected differences and
   can exit 0 without measuring every selected case. Read the completed
   native receipts on both arms and compare per ID, not return codes or
   aggregate totals. Fail on setup/timeout, incomplete evidence, new
   failure/missing/extra/spurious/unmeasured rows, or any selected protected
   ID that is not a recorded match on both arms. Pre-existing nonprotected
   refusals or differences may remain only when the same live base and
   candidate show the same verdict **and** structural diagnostic/rejection
   reason; keep their raw evidence. Require independently reviewed
   explanations of all other changed outcomes. The strict gate's seven
   historical failures stay visible and unmeasured by this source verdict.
5. Validate receipt provenance outside the candidate's control. The
   owner-approved coordinator executes the exact trusted evidence verifier
   and checks its output, official run/job/artifact identity, and current
   integration tree before merging. Continue to require actual ordinary CI
   and `fleet-policy`. A merely named green check, candidate-supplied
   workflow, or link in a PR body cannot authorize admission. Unknown
   changes stay on the existing full procedure.

Do not run candidate code with release credentials or write access to
published artifacts. The comparison job produces read-only Actions
artifacts; the trusted verifier checks exact producer/job identity and
authenticated artifact SHA-256, not a claim written in a PR body.

### Small verdict record

Reuse existing paired/native JSON receipts, GitHub jobs and artifacts.
The consumer of the gate needs one summary, with these required fields:

| Field | Meaning |
| --- | --- |
| `schema`, `disposition` | `zxsh.source-integration.v1`, `source-only-pass`; never a release disposition |
| `base`, `head`, `integration_tree` | Full exact Git objects; main movement invalidates a stale integration tree |
| `scope_sha256`, `verifier_blob` | Independently reviewed exact changed-blob and exact test-ID plan, and the trusted verifier |
| `reference`, `inventory_sha256`, `ratchet_sha256` | Locked reference and complete canonical input identities; unchanged on both arms |
| `checks` | Ordinary CI and Fleet run/attempt/job IDs, checked for actual success and exact tree |
| `evidence` | Both source/product receipts and paired/native artifacts: run, attempt, job, artifact ID, archive SHA-256, plus producer fixture identity; three binary digests per arm in the referenced product receipts |
| `observed` | Exact resolved cohort IDs (or their digest in the receipt), protected measured count, IDs and disposition of every remaining nonmatch and every transition |

Before extending this beyond a reviewed one-time pilot, demonstrate
negative controls for wrong product/producer, stale tree, empty/narrowed
native selection, missing protected ID, new divergence, and a candidate
modifying its own gate. The pilot retains the exact checks below and all
actual original evidence. No generic automatic source admission exists.

## Pilot activation: trusted coordinator, not a new GitHub platform

**Pending owner decision.** This is a proposal, not permission to merge.
Live inspection of public personal repository ID `1471404024` found active
main ruleset `30743002`: strictly up-to-date `fleet-policy`, GitHub Actions
App `15368`, no bypass actors; no independent required-workflow rule.
[GitHub's personal-repository rule documentation](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets#require-status-checks-to-pass-before-merging)
supports binding a required status to an App, but the name plus App cannot
distinguish two workflows from GitHub Actions. Organisation-level required
workflows and merge queue are not available here. Do not add a similarly
named second required status and call it tamper-proof, change the ruleset,
or publish a status from the proof-only workflow. This is a mechanically
checked coordinator admission within the existing Fleet integration/claim
discipline, not GitHub-native enforcement against a writer ignoring that
discipline. Stronger remote enforcement would require a separately
approved trust mechanism.

### Exact pilot evidence

Only this pair is admitted for review:

- main `7a091b2c1ef55f1330291661565b3791ab18abe8`, tree
  `ecc7d0b7fb6b3c86912419c1ad5d56a2a56cea2f`; #253 head
  `681004591f8b404ab4e4d664ca175ead65ad2c98`, tree
  `32af51891586da6e85d4239f817f68d7639f1e61`. The prospective merge's
  complete tree must equal that head tree. Exactly five product/test
  leaves changed; reference, ratchet, gate code and workflows are identical.
- [Original red source-pair run 53268608918](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53268608918),
  driver `4fcb9cb5209436bcacd87e6c829f0df9bd7ab707`, job
  `164963738567`, attempt 1, artifact `18454662743`, ZIP SHA-256
  `f18f9529f7c5d7464dcbb2121ccc407ae3c660cccd006a6f70cf6df2e7a7f357`.
  The native ReleaseSafe arms agree on all 276 IDs: 231 passed (all 231
  selected protected), 39 unsupported and six different, none unmeasured.
  No changed verdicts. Keep the original red verifier report.
- [Independently replayed exact adjudication](https://github.com/joshuarli/big-pile-of-zig/commit/a423f18dac85bb28c636d17ab06b850c18a99498)
  pins code blob `d0a592d7f44d40c34b8f079ee16bb5dc457be516` and evidence
  blob `ce3959dfdbe214b845744cf1f90e171940513252`. Five diagnostic
  differences were observation-path/validated preview differences; one
  additionally had observed trace start/duration values, not changed
  event IDs/order, spans, signal fields or pre-cancel timing contract.
  The eleventh direct control was a genuine expected rc2 and original
  manifest hashed a prior absolute checkout, not its redacted archive.
  All three actual hosted rc2 streams match each other; the verified
  normalized hash is `5621fa6672bd0e7c4df0f92e6d7a64c3508686451f43510b7d4b31897fb4d1ee`.
  The replay passed 25 negative controls. No runtime test was rerun.
  It does not resolve the existing signal trace defect/BPOZ-342.
- [Authenticated read-only hosted replay 53271957624](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53271957624)
  uses driver `ef60253e7ba8ec9db33c7e8b897ef4a35c21236b`, workflow
  blob `a5b8623ed369a1a995878dbef2e9ccee1377512d`, workflow ID
  `477593458`. It checks the original numeric identities, product triplet
  bytes, inventory/ratchet hashes, complete selected IDs and proof replay,
  and records the observed prospective pair before and after replay.
  It is a read-only proof check, not a check attached to candidate SHA,
  not authorization, and remains pending at proposal time.

### Coordinator procedure (fail closed, before any merge)

1. Confirm explicit owner approval of the scoped source policy and this
   pilot, the live winning Fleet claim and the serialized integration
   lease. Use `fleet prs --json` as read-only triage, not authority.
2. Query official GitHub APIs for repository identity, live rules, PR
   base/head and synthetic merge, their commit/tree identities, and
   exact changed paths/blobs. Require the exact pair above and clean
   five-leaf delta. Keep both original qualification inputs and raw red
   proof unchanged. Authenticate the proof run path, driver SHA, attempt,
   numeric producer job and artifact identity/ZIP SHA. Check actual
   hosted replay job success, workflow ID/path/blob and driver SHA,
   attempt 1 and artifact digest; compare its replay JSON against the
   reviewed committed evidence. A green similarly named workflow cannot
   substitute. Pin the archive/product hashes from the independently
   reviewed evidence, not PR text.
3. Independently execute the reviewed offline replay against the
   authenticated original ZIP and precise local receipt bytes (read-only;
   checkout the reviewed evidence revision, not the candidate):

   ```sh
   python3 -I -B trusted/.github/proof/zxsh-source-replay.py \
       source-evidence.zip focused-a160b271.json > observed.json
   jq -S . observed.json > observed.sorted.json
   jq -S .replay trusted/docs/evidence/zxsh-source-68100459-offline-replay.json \
       > expected.sorted.json
   cmp observed.sorted.json expected.sorted.json
   ```

   The local receipt is Git blob `268673af1b53261a52141f99bb4b62c22af4ad99`
   at `90408d3ff512f45585fbc72d2a184f27762d73e6`, SHA-256
   `5b66ba85d16229ae2b119753613ca0a8a9f06b92bfd8a2ab685e46e4111857ae`.
   Independently verify original ReleaseSafe triplet hashes, static musl
   target, exact 276 IDs and protected 231 intersection against pinned
   b293 inventory and immutable ratchet; no unmeasured or new loss.
4. Require exact-tree ordinary CI and Fleet policy success on actual
   current candidate/synthetic merge; inspect all 22 required jobs, not
   only rollup. Authenticate run/attempt workflow identity and actual
   checkout tree plus required Fleet context App id. The latest candidate
   runs are `53268313692` and `53268313768`; verify current completion,
   no stale/skip/default-green substitution. Independently review source
   impact boundaries, original red and offline corrections. Keep the
   accepted receipt with exact facts in durable evidence, not prose-only
   claims of a pass.
5. Inside the same serialized merge lease, reread main SHA/tree, PR
   head/base/merge tree, effective rules, claims and check states just
   before the expected-head merge. Any mismatch, new job failure, approval
   scope change, or main movement means HOLD. Only with all above true
   and express owner authorization, the coordinator may mark ready and
   perform normal non-admin merge with the expected head guard:

   ```sh
   gh pr merge 253 --repo joshuarli/big-pile-of-zig --merge \
     --match-head-commit 681004591f8b404ab4e4d664ca175ead65ad2c98
   ```

   Do not use auto-merge, admin, force, or direct main update. Strict
   up-to-date Fleet policy and the coordinator's serialized main lease
   jointly prevent an unchecked moving-base merge; GitHub has no explicit
   expected-base argument to this command. Verify the actual resulting
   merge parents and tree, keep the receipt, and release the claim only
   for completed scope. This admits source, not ticket/release closure.

An unrelated main update, even a docs-only policy merge, invalidates this
exact pair's eligibility. Keep earlier evidence as historical, reconcile
and prepare new exact base/candidate evidence; never silently reuse an
old qualified pair. Do not land this proposal before the one-time pilot
if doing so would move its base. A permanent policy change needs its own
review after the pilot; no current source or release gate was changed.

## Pilot evidence and order

**#253 historical focused evidence:** on the earlier head `a160b2712ce4985a2b088c5841048c1c29050645`,
ordinary [CI 53234757157](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53234757157)
and [Fleet policy 53234757114](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53234757114)
passed. The published historical [seven-case run](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52936402645)
proves the older combined product, not the reconciled head. The fix changes
command tokenization and runtime status identity, not the interruption
ordering code; status allocation and transfer still matter to that path.

Require both recovered cases plus the existing positive/negative neighbors
covering single `?` propagation, non-command `??`, expressions, splices,
capture, pipeline, spawn/wait, equal status copies and distinct children,
failed exec, and parallel transfer. Read the existing case environment
from the selection; test the negative control on the base without changing
the Rust oracle. Use the following existing b293 native files under
`tests/xsh/`, with the `.xsh` suffix:

```text
command-continuation  parser-diagnostics  parser-forms  run-argv
statement-propagation  run  stdlib/process  stdlib/process_usage
run-accept-stream-capture  process-stream-ownership
signal-hook-pipelines  process-regrouped-cancel  par-map-thread-limit
```

These 13 files contained 276 IDs in each old #252 native map (231
passed, 39 unsupported, six different, no unmeasured). That is historical
feasibility evidence only, not the comparator for #253. The actual rule
uses clean same-context #253 base/head inputs and the immutable b293
inventory. Scope changes require independent review. Do not interpret a
clean cohort as resolution of the signal/deadline release hold.

**#252 next:** this is not just new CLI registration. It changes existing
loader provenance, prepared-cache identity, discovery, embedded modules,
and rootfs. Its source gate must exercise existing ordinary resolution,
diagnostics, cache revalidation, discovery, and the confined opener,
alongside the actual post-pin module graph consumer. Rebase only as needed
for the real integration tree. Require the exact unchanged post-pin
nine-case fixture and both actual Buildlib graphs (schema and product
identity, including the seven-module tool graph); on a single current
Buildlib pin/tree compare all 12 dependent nested cases and all commands.
Run the whole current consumer differential with both the published f95
baseline and the exact candidate against the same pinned Rust product,
retaining named ID deltas, requiring zero new mismatches and all necessary
module-graph differences gone. Prior 626/628 is not contemporary
qualification. The previously reported 7/9 graph-contract result still
blocks this lane; fix actual gaps or separately review an explicit
security-safe compatibility decision, not a release-environment exclusion.
Never read a file outside the declared root to manufacture a diagnostic.

## Release and adoption are unchanged

A source-only verdict can neither promote nor remove any of the 17,774
protected outcomes or replace the canonical b293 reference. The full
strict procedure remains mandatory before publication: a genuinely
admitted stock fixture, two exact independent native results and all
protected outcomes, paired/sweep/frontier and both pinned consumers,
strict lifecycle/endings, and authentic qualification of the exact unpacked
archive with native fixture overrides disabled. The immutable calendar
overlay remains separate; it is not canonical equivalence.

[BPOZ-342](../work/tickets/BPOZ-342.json) still requires causal evidence and
a passing unchanged release acceptance gate. Neither a quiet non-repro nor
source integration lifts it. No experimental release, Buildlib trial pin,
production Rust change, or broader policy mutation is part of the pilot.
The current packaging command only builds an archive and cannot publish;
none of the proposed source-check steps are allowed to publish.
