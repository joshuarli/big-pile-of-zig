# Post-reconciliation absent-backreference guard

Staged (not production) combined source:
`5630bda0ea99660caf199140c8f56efaabba9d99`, exact parent
f56cf8187d1a8d770ae0ff21ab7ef28001fdc7fa. Only regexec.c
(ccac5333ec22e860905431d78a9b10c67d1de6a1) and added test fixture changed.
Before forming the backreference pointer, reject a nonparticipating
group (negative start) or reversed span; genuinely empty participating
groups still match. The separate prior v1 evidence preserves the actual
new regression that made this latent donor defect reachable.

Probe exact SHA-256 values:
combined offset `55f0a2230e3ecf520222b1bda53661b5e776412657c622aada2a09eec0e9820e`;
base legacy `bf158b43c1289147ccfe912e28f287dc1d117348ee96a363e6d74ea964f9141b`;
combined legacy `f614c95a097a6f57b7d31581f20dc282c36e91094930082248178c535df1e4c8`.
Same pinned Zig 0.17.1 static Linux musl and local GNU glibc2.41.

* 23,904 exact prior offset rows: 23,886 whole spans all match
  independent model and GNU, zero introduced discrepancies; all 18
  directed captures have zero independent-model discrepancies, two
  unchanged GNU optional-tail capture preference differences, no new
  regression. Absent backreference rejects, participating empty passes.
* 22,594 original counted comparisons: zero introduced discrepancies;
  four pre-existing diagnostic/capacity/parent-local capture contract
  differences remain. Input row hashes match original receipts.
* 15,488 independent anchor endpoint controls: zero donor/model
  differences. The 557 GNU/model disputes are still explicitly excluded
  from GNU agreement claims.
* Additional seven required POSIX BRE controls all pass against GNU and
  independent expectations, including an ordinary unguarded absent
  optional capture that all prior donor arms had falsely accepted, and
  genuine empty/nonempty participating captures. The initial extra
  control run stopped at an old GNU ERE backreference extension
  difference; its output remains archived. Reclassifying that extension
  explicitly yields two unchanged ERE diagnostics, one GNU-positive
  mismatch across all four arms, not a required POSIX BRE claim.

No XSH wrapper build, final product/tree verification, performance/compile
growth qualification, production decision or BPOZ reference refresh is
claimed. XSH #1727 owner and canonical reference must resolve source
integration, after which the actual full native product and BPOZ gate
remain mandatory.
