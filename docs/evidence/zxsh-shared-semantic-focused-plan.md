# Shared semantic focused native proof (inert)

Exact candidate: `31e54a737a0e17f05df39a21027dc9a431dcf725`, tree
`cdeaeb030fc9e65e393cc6f0b1f47f010be03f75`. All source, canonical b293
reference, 18,939 native reference rows and 17,774 protected IDs are unmodified
by this proof. A coordinator must review and activate the workflow explicitly;
it resides in .github/proof, never .github/workflows.

The plan uses the same immutable pinned Linux fixture/runtime archive as the
prior core proof (6b38596c), and an independently readback-authenticated old
a3d60b53 artifact. Only source identity binding and one previously diagnosed
`import-eager` direct witness path-owner normalization are changed in the prior
core runtime script. For that one witness use actual relative invocation with
the complete observed executable and helper-owner fields, each exactly once,
and exact helper/script digests. Do not delete lines, broaden normalization,
or treat a new difference as allowed. Raw stdout/stderr remain preserved.

A single Zig 0.17.1 native AMD64 ReleaseSafe verification-mode compile DAG
installs all three actual binaries and one named filtered native test
executable. The temporary build-file overlay is the base app build.zig plus
one proof-only selection/install step, restored byte-for-byte before any
runtime gate, even on error. The generated test_paths identify the same
actual emitted binaries, checked against each installed hash. The 43-unit
executable and separately compiled three-case rootfs test group are not other
shipping product builds. No skip, missing or substituted test is admitted.
No activation and no integrated tests have run at staging; only YAML parsing,
shell syntax, Python AST checks and pinned Zig formatter checks have passed.

- 19 named callee-default, 15 named pattern, 6 named W9/prepared-cache, and
  1 named root-bound loader unit = 41; two anonymous declared test roots = 43.
  Every compiled exact name and ordinal is verified, not source line numbers.
  Rootfs separate: three existing/current native private confinement controls;
  any omitted or skipped test holds the gate.
- Existing core exact scopes: 104 checker direct controls and two native
  witnesses, 26 checked-applet controls (12 Rust, 14 Zig), 28 protected original
  lint IDs, seven module native cases (known unsupported retained), 24
  module-cache controls, 20 fused controls, 11 prior paired IDs.
- 31 new structural-pattern paired IDs, from the exact selection's 6561
  non-comment rows. Combined paired selection = 42 exact unique IDs.
- 51 native original IDs: 25 protected defaults, three in-place errors
  including the mandatory `test_method_failure_in_enclosing_expressions`,
  and 23 pattern cases previously unsupported. Exact selection, no ratchet
  change, all raw verdicts retained. Unsupported and new divergence are
  separate; this focused original suite is held if any remain.
- Module rooted regular admission: exact original graph9 and reduced
  native1, 21 exact direct frozen Rust probes (12 must refuse), 25 direct
  graph controls including two current Buildlib graphs, 12 unchanged
  nested Buildlib tests. The old graph25 strict early-containment controls
  do not waive a graph9 diagnostic mismatch. Do not read an external
  target to obtain an imported file name. No live devices or privileged
  fixture operations are introduced by the new rootfs tests.
- Reference/module cache scope: exact source fixture and current Rust
  release artifact identity, old core W9 cache witnesses, current
  canonical import alias, and private disk/symlink/mirror observations
  preserved. Current Buildlib checkout remains unchanged.

This is deliberately a **verification-mode** (`native_tests=true`) product
triplet, because that is the prior core qualification contract. Exact current
eval.zig allows fixture account-path overrides, XSH_MODULES_DIR, TTY
directory overrides (XSH_UNIX_TTY_DIR/SEED_INIT_TTY_DIR), applet.test_host,
and test signal-hook arming under that flag. Neither loader nor module graph
has a direct native_tests branch; the new product replay clears inherited
environment and uses only private ordinary fixture files. That does not
qualify the shipping native_tests=false product or replace the existing
shipping acquisition/archive checks. Full current Buildlib 588 tests/10
commands, Repomod 1396, and independent full native inventory/sweep/frontier
qualification remain separate. BPOZ-342 experimental release hold remains.

The extension seam is the exact reviewed source/tree and typed selection
manifest. Integrate scratch/count or recovered #212 only after independently
validating their source and acceptance controls, then rebind candidate
identity, overlay's specifically reviewed named tests, exact manifest IDs,
and prior source-pinned proof scripts. Do not use an unpinned prefix/wildcard
or run their old receipts on this unintegrated candidate. No source merge,
production default or release, live PR, or ticket closure is authorized by
this plan.
