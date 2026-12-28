# BPOZ-291/302 tooling convergence (source-only)

Experimental source base a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35, tree 5a03b1b766cc8b6379b568dc2dea16c69929cd17.
Foundation 88c37ad65c5261e6b0ca11ace62347496119a425, reference
b29303014216eda9e3ec3625f37d1b89d9003c34 from this base's existing pins.
Canonical main's older qualification is separate. This tree has not been
built or promoted. No pin, ratchet, frontier, cache, or proof ref is changed.

Seven held stages, all exact immutable Git checkpoints:

- Counted branch + static site + child source-only coverage:
  347a72a10fbb969219adf68695ed3ec79ac11a60.
- Profile comparison: 76d1f896aefad2882a3b873c210fd66e21529f9e.
- Narrow scalar interface comparison: 7a19fe109fa5fd8f7a935349bf6f89b5584f166c.
- External literal flag signatures: 2a6c38cebc369e677ccc911e76893f0f7cd064ae.
- Passive checked applet contract: e4e2a9259dbb8f85bfa676942c342b0a75259120.
- Written structural grep/refactor: d471b39b68cc975e677be8233d73917375600b8c.
- Checked nested reveal diagnostics: 30773785ff47dfb47d97610623db8e3e92467662.

All 160 stage-added files are copied by exact Git blob ID, including every
historical actual raw oracle/fixture and the independently tested leaves.
All 70 stage-additive paired case rows are appended to the exact base
selection, no row removed/replaced and no case ID overlap. The 70 new case
rows are unapplied qualification requests, not accepted ratchet results.

## Convergence procedure

Three-way source merges against each stage's true parent/merge base;
experimental flags/applet/grep/reveal changes use exact 5ede5607 as
their stage base rather than absorbing the pin-only ancestor divergence.
Main has all five disjoint hunks (coverage, profile, scalar compare,
signature config preflight, reveal output); lower is the original coverage
scope. Two conflicts were resolved explicitly:

- eval child coverage uses a0989's existing global resolveExec resolver,
  followed by the original child path/argv/cwd/executable identity
  condition. Neither ordinary execution nor cancellation/command
  supervision is replaced.
- zxsh preparation uses a small prepareImportingWithCoverage adapter:
  preserve a0989's missing_import.offer on rejected preparation,
  with or without the optional nonserialized coverage recorder. The
  ordinary prepareImporting function retains its signature and calls
  the same helper with null observation. Reveal diagnostics then merge
  cleanly after actual checking/lowering/verification.

Converged modified file blobs:

- Coverage.zig: e83d5a5c82aa212856bda9e06991ecd532bfc902
- eval.zig: 2a23749e4dff2116bc40625d685fc9890c51eb95
- lower.zig: 1c1f19c52ce739c4cd12ebae70bfd6b3c3765035
- main_xsht.zig: 764e0a3649995688073700e4cb06e744fa90d86a
- xsht_discovery.zig: d45b011f6d01b148f512d3ca14b8aef683381c8c
- xsht_grep.zig: 34b3549362ec4e43d83c90fffc49687df0e6127a
- xsht_lint.zig: 7194d3ea49190026cf46178f1f29e89b7242ad7d
- zxsh.zig: c2ad758d53f2c925b54e750aee1fe265f2d63c8b
- selection.tsv: 0fb5e69b3a59288df332685df89c1c760a41a359

The AST-only source leaves were individually executed where recorded
in their respective historical evidence directories. Integrated source
has not been compiled, and no combined native or consumer run is
claimed. In particular:
- Module text coverage and exact admitted child/branch report shapes
  are not the full coverage protocol. No fabricated import JSON,
  unobserved/nested children or unavailable branch counts.
- Profile compare is actual report parsing/comparison only, not fake
  runtime sampling. Runtime-stats/frontend-stats/ir-tags remain held.
- Scalar compare supports the independently scoped checked interface,
  not unqualified stream/generic/module/complex result contracts.
- Applet argument parser and checked loader are present and standalone
  leaf-qualified, but shared lint activation is deliberately held until
  actual full application metadata and command segment-span qualification.
  Selected applet configuration explicitly refuses; external flags remain
  active. No silent success from a passive leaf.
- Structural grep/refactor adapter has frozen actual reference line and
  rewrite-byte controls; full parser replay and dry-run display/formatter
  parity remain outstanding.
- Nested reveal source is b293 diagnostic contract; actual unrelated
  compiler errors retain their genuine messages, not fabricated Rust
  verifier reasons. Multi-file JSON end-coordinate edge remains separate.

No shared semantic, lint-debt, or subtraction branch is incorporated here.
The parent coordinator owns further convergence, compile slot allocation,
paired native proof, and any canonical merge decision.
