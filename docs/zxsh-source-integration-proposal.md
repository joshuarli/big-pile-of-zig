# Scoped ZXSH source integration

Owner decision (2027-01-02): independently qualified, impact-specific source
merges are permitted. **The strict release gate is unchanged.** The first
pilot, #253, merged normally at `14db78d67a42d568c990494b21276637d1c2cfaa`.
Rust remains the production default.

## Admission

Use the existing native parity driver, clean pinned ReleaseSafe static-musl
base and candidate triplets, and an independently reviewed, immutable
impact manifest. The manifest fixes the base, head, integration tree,
changed source blobs, frozen test inventory, exact scope IDs, protected
intersection and direct candidate controls. Include shared behavioral
effects, not only changed filenames or newly added cases. Unclassified or
unbounded changes require the full qualification procedure.

- Require the exact current base/head/merge tree, ordinary CI and Fleet
  policy success, actual job/workflow/product provenance, and a live Fleet
  claim. Preserve the stock unprivileged fixture and every raw receipt.
- Both arms must measure the same nonempty exact scoped native IDs. Preserve
  every affected protected outcome and every matching legacy outcome.
  No missing, extra, spurious, unmeasured, setup-failed or new divergent
  outcome may be admitted. Existing nonprotected outcomes may remain only
  with exact structural reason agreement. Review every other transition
  against the retained oracle; no blanket exception, skip or deadline change.
- Independently verify exact paired/direct results and negative controls
  outside the candidate checkout. The candidate may not alter its own scope,
  verifier, pin, ratchet, gate or evidence. Authenticate the original and
  any separately reviewed correction; retain the original raw verdict.
- [The read-only coordinator checker](zxsh-source-admission.md) implements
  the first proof profile. A new scope needs its own reviewed profile and
  controls; #253 normalization is not a transferable waiver.
- Hold the coordinator integration lock from live admission through the
  normal, non-admin expected-head merge. Recheck current identities and
  winning claim; if anything changed, reacquire exact proof. Verify final
  merge parents and tree. No new GitHub status, ruleset, bypass or release
  privilege is granted by this policy.

## Pilot result

[Native proof 53277256868](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53277256868)
retained all 231 protected outcomes among 276 scoped IDs, with 39 shared
unsupported and six shared differing legacy outcomes. Its original red
review remains preserved: the independently corrected verifier admitted
the actual tempfile alphabet including underscores, with nine additional
negative controls (34 total).
[Independent replay 53280648368](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53280648368)
matched the locally rerun receipts. All 22 ordinary jobs in
[53276811612](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53276811612)
and [Fleet policy 53276811639](https://github.com/joshuarli/big-pile-of-zig/actions/runs/53276811639)
passed. The executed [admission receipt](evidence/zxsh-source-253-admission.json)
binds the exact base/head and reviewed tree to the normal merged result.
The earlier proposal revision is historical evidence, not an active gate.

## Release and adoption

Full `zxsh-qualify`, independently admitted stock fixture, two exact
independent native results, all 17,774 protected IDs, paired/sweep/frontier,
both pinned consumers, lifecycle/endings and exact unpacked archive checks
remain mandatory before release. The canonical b293 pin and ratchet are
unchanged. The separately reviewed calendar overlay is not a reference
promotion. BPOZ-342's incorrect-success causal diagnosis and unchanged
release gate remain open. No source-only verdict promotes a pin, ratchet,
experimental release or Buildlib trial. No source-only merge alone closes
a release-dependent ticket.
