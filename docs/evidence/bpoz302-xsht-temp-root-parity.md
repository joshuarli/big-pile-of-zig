# BPOZ302 tooling note — test temporary root spelling

Status: source-proven difference, not yet a direct matched native fixture.
Separate from the prepared dynamic-module image work. Neither changes the
canonical pin or the current native qualification environment.

Pinned Rust XSH b29303014216eda9e3ec3625f37d1b89d9003c34:
- `crates/xsht/src/xsht/test.rs` (191a122ad46092b9a3e93e09200856fb17fc3eeb),
  lines 1877–1881 creates the test temp root and canonicalizes it;
  2765/2779 installs that canonical path into TestContext.temp_root.
- `src/runtime/eval/lowered_run.rs` (8ea8f7abe3d1302860c7573ec509536cf3594121),
  7917–7925 obtains the logical test path, creates the host directory and
  returns that logical Path.

Exact BPOZ 6004364f498fcf6badcc3744778751944e47bbf5:
- `apps/zxsh/src/main_xsht.zig` (6ec762f27170899f6f4663784afe1a0c3c03eb69),
  line 422 reads TMPDIR unchanged; 2241–2261 joins it to the fresh test
  root, creates/opens it and returns the joined spelling, without
  canonicalizing.
- `apps/zxsh/src/eval.zig` (daf6e69d75c4c4690d8ce0b11e2f9e0343914ba8),
  22316 copies host.scripts.temp_root and 31457–31485 preserves the
  logical child spelling when operating on the host path.

Therefore, a relative TMPDIR could expose a relative TestContext root in
ZXSH where Rust exposes an absolute canonical root; symbolic-link spelling
is another potential difference. Confirm with unchanged public xsht and
zxsht interfaces using one fixture that consumes ctx.temp_root,
test.temp_dir, test.temp_file and test.temp_path under an ordinary,
private fixture root; test absolute, relative and symlink spellings,
nested test script cwd changes and cleanup. Capture actual relative versus
absolute/canonical path, statuses, filesystem observations and raw output.
If confirmed, fix the root creation contract in isolation; do not globally
absolutize synthetic TestContexts or test.temp_dir logical-child behavior.

The actual native gate already supplies absolute TMPDIR, so this is not
an explanation for the two prepared-module cache failures:

- `scripts/zxsh-parity.py` blob 988265f0f05d2799a541b7cf8eca67edb8815bba,
  lines 1657–1669 resolves parent and creates an absolute native run
  directory, 2567 chooses the file base under it, 2458–2460 passes
  base/work, 3305–3323 passes TMPDIR=str(workdir/'tmp') with cwd=workdir.
- Absolute path spelling appears in the actual archived W9 missing-trace
  diagnostic. No alternate staging root or test environment is necessary
  to admit an absolute explicit cache path from test.temp_dir.
