# ZXSH source-integration gate proposal

**Review only; not active policy or permission to merge.** The existing
[full integration procedure](commands.md#repomod-fleet-checks) remains in
effect until a reviewed change installs a required check. Nothing below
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

Run an independently reviewed scope and verifier from the protected base.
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
5. Validate receipt provenance on a trusted job outside the candidate's
   control and require the resulting `zxsh-source-integration` status on
   the exact integration SHA. Continue to require `fleet-policy`. The
   current main rules require only `fleet-policy`. Require a trusted
   workflow identity as well as the status name; do not activate based on
   an elective workflow, similarly named check, or link in a PR body. An
   unaffected PR can satisfy the check only when the protected-base changed
   path comparison explicitly classifies the entire delta as unaffected.
   Unknowns fail closed or use the existing full path.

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

Before activation, demonstrate negative controls for wrong product or
producer, stale tree, empty/narrowed native selection, missing protected
ID, new status divergence, and a candidate modifying its own gate.
Demonstrate one positive receipt from an actual candidate. Do not fake
success to admit the pilot.

## Pilot evidence and order

**#253 first:** on the proposed head `a160b2712ce4985a2b088c5841048c1c29050645`,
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
