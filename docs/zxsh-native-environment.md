# ZXSH native environment admission (offline proposal)

This is a checker for a future trusted executor receipt, not a fixture launcher,
a policy change, or proof of native qualification. It does not run Docker,
candidate code, fixture probes, or system commands. No workflow is activated.
The exact reference (b2930301), case inventory, protected outcomes and historic
records are unchanged. The next experimental release remains held.

- The trusted caller must independently bind LIVE to official run/attempt/job/
  runner identity, driver and candidate tree, running container ID, exact
  work/scratch root, and the actual bound mount. Compare the same LIVE tuple
  for executor capture and both witness receipts. Scratch must be a canonical
  absolute non-root path. The suite-specific `/tmp` exclusion follows the
  existing `docs/commands.md` reference qualification requirement (the pinned
  consolidation-prepare fixture rejects artifacts there), not a generic host
  policy. Do not accept a provided
  JSON file as identity, or infer candidate confinement from a Rust reference's
  embedded historical provenance. Capture effective context under normal
  settings (configuration plus effective profile) and retain authenticated
  raw receipts. The validator only compares normalized facts and digests; it
  cannot verify that those facts came from a trusted producer.
- Policy is immutable input from the coordinator's reviewed revision, never
  synthesized from the executor. A context requires a reviewed exact kernel
  release/build, effective confinement fingerprint, filesystem, matching
  stock launch and context-bound witnesses. Stock launcher options are
  necessary, not a proof of effective confinement. The fixture image digest
  is needed, but it says nothing about actual host kernel or filesystem depth.
- Require separate witnessed setup for the wide, rooted, and procfd fixture
  shapes. The frozen sources need 52 levels of 200-byte components, 5,000
  rooted levels, and 32,768 procfd levels. Exercise-equivalent setup evidence,
  not a reported PATH_MAX, a nominal ext4 label, or success on the host rather
  than the exact test mount, is necessary for review. There is no positive
  same-fixture stock witness in the recovered receipts. No new probe was
  designed or launched by this proposal.
- Bind the calendar witness to the reviewed deterministic fixture source and
  same executor. An observation based on a favorable wall-clock day or a
  substituted date is not acceptable. The calendar correction is separately
  reviewed, and there is no admitted calendar fixture digest in the proposal.
- Once the independently reviewed collection and an equivalent stock context
  exist, evaluate this before expensive native sweeps; if it exits 2, archive
  the input and output as `environment_admission_failure`, not a runtime or
  ratchet regression. It does not authorize skipping any row. Exit 0 means
  only that the inputs are consistent with reviewed admission requirements;
  ordinary, strict native, independent-agreement and release gates still run
  unchanged. Keep both independently captured environments and compare their
  admitted cohort before counting agreement.

The receipt decoder rejects unknown capability IDs, and the validator carries
known capability IDs, failure reasons, and classification as string-backed
enums. Schema and platform wire values are parsed into their enum at the
validation boundary to retain specific rejection reasons; the JSON wire
spelling is unchanged. Failure reasons are never derived from diagnostic text.

## Evidence

The local XSH validator was exercised with pinned Rust XSH
05cec99bc39763b404473e53a82a91b471a5f492, SHA256
ca17fa96165b9581f0fb806fa0bdbecdd30b523227a07e91d249e6afc5c89854.
Run the permanent offline controls with the independently pinned XSH:

```sh
xsh scripts/test-zxsh-native-environment.xsh
```

Forty synthetic CLI controls (two synthetic admissions and thirty-eight
rejections) passed. This tests actual input digest binding, exit status and
machine-readable output; neither approved environments nor production evidence
is fabricated. Four passive archived controls separately rejected as expected.
No actual admitted receipt exists. Raw archived bytes were checked against
their exact ZIP, tar and member hashes. Tests are offline controls, not CI
activation.

Historical run 52439758027 records non-default confinement and Linux
7.0.0-1021-aws. Its actual passes remain historical evidence. Run 52916698154
records the same image/case set under stock launch and Linux 7.0.0-1024-azure,
but four deep-path fixtures lost protected outcomes. Diagnostic 52928122048
used a different fixture and UID and cannot be imported as a positive witness;
its stock-container observations report ENAMETOOLONG at 40/4,059/4,059 levels.
The old Rust reference-producing driver uses non-default launch settings;
do not dispatch it as an equivalent qualifying route.

Review order: first approve the deterministic calendar source and a trusted
normal-policy receipt producer; then review real context/capability witnesses,
add only demonstrated policy entries, integrate as a preflight in the existing
stock candidate qualification path, and prove the cohort before resuming held
PRs. Do not change host settings, proof scope, deadlines, pins or ratchet.
