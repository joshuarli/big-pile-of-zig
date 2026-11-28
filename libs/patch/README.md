# patch

Diff and patch for XSH: the unmodified `pedronaugusto/parallax@6a2e6d1`
computation (line diff, git-identical unified output, unified patch parse and
GNU patch's offset/fuzz application) plus a small XSH-facing layer that reads
git extended headers and publishes files through `libs/rootfs` descriptors.

The donor's `aegis` scalar contracts are supplied by `aegis.zig` in this
package; no second dependency is imported. Its reference corpora are in
`testdata/` under the donor's MIT license. Supported targets are macOS and
Linux, inherited from `libs/rootfs`; another target has no confinement
mechanism and is not supported.

## API

```zig
const patch = @import("patch");

var arena = std.heap.ArenaAllocator.init(allocator);
defer arena.deinit();
const a = arena.allocator();

const d = try patch.diffUnified(a, old_text, new_text, 1, .{
    .old_name = "original.txt",
    .new_name = "modified.txt",
});
// d.files is 1 when there is a hunk, d.hunks counts them, d.text is the patch.

const result = try patch.apply(a, io, root, patch_text, .{
    .strip_components = 0,
    .overwrite = false,
});
// result.files and result.hunks count file sections and hunks.
```

`diffUnified` accepts an `i64` context and fails with `error.Diff` on a
negative one, as XSH does. The patch names are supplied by the caller; XSH
takes them from the input paths' file names, which this library does not do.

`apply` takes an already opened `rootfs.Root`; `applyPath` opens the parent by
host path and the root leaf with symlink following disabled in the same open,
so a swap between a check and the open cannot redirect the anchor. Both
return a closed error set. `patch.errorKind(err)` maps it to XSH's names: `patch`,
`patch-parse`, `patch-path`, `patch-escape`, `patch-root`, `patch-mode`,
`patch-binary`, `patch-apply`, `patch-read`, `patch-write`, `patch-remove`,
`patch-create-dir`.

## Git policy

A section's `diff --git` line and extended headers decide its operation:

- `rename from`/`rename to` and `copy from`/`copy to` move or copy the source
  after applying that file section's hunks. Rename removes the source; copy
  keeps it.
- `new file mode` creates, `deleted file mode` deletes, and `old mode`/
  `new mode` change the published permissions. Modes `100644` and `100755`
  publish as `0o644` and `0o755`; a section with no git mode keeps the source
  file's mode for edits and uses `0o644` for a create.
- `120000` (symlink) and `160000` (gitlink) are refused with `error.Mode`.
  `Binary files … differ` and `GIT binary patch` are refused with
  `error.Binary`. `index`, `similarity index` and `dissimilarity index` are
  accepted and ignored.
- Extended headers are read only when `git_headers` is true. With `false`,
  only `---`/`+++` names decide the operation.

Paths are never host paths: `strip_components` removes that many leading
components, then absolute paths, `..` components, empty paths and NUL bytes
are refused. Missing ancestors are created beneath the root. Symlink
ancestors and symlink or directory targets are refused as an escape or a bad
path; regular-file targets require `overwrite`.

## Rooted publication

Patched bytes are computed in memory and published once by
`rootfs.publication.writeFile`: a private file beside the destination is
written and synced, then renamed into place and the directory is synced. A
hunk that does not apply therefore leaves its target unchanged and stages
nothing. Earlier file sections in the same patch stay published when a later
one fails, as in XSH. A stage left behind by a failed sync is removed by
rootfs; the published result is either the old or the new file.

## Verification

- `./zig build test-unit -Dmodule=patch` runs the donor's git 2.55 corpus
  (600 edit-script pairs under five variants, 1483 unified bodies, 282
  whole-function bodies, 3015 merges and 680 marker texts), the GNU patch 2.8
  corpora (488 applications and 400 reversed-hint applications), the
  semantics tests and the recorded XSH contract replay.
- The five cases in `tests/xsh-contract/patch` were recorded by
  `scripts/xsh-oracle.sh` at XSH `88c37ad`; `libs/patch/tests/xsh_contract.zig`
  replays their stdout and effect bytes through this API. They cover the
  ported `diff.xsh` and `patch.xsh` cases, git rename and mode headers, a
  rejected hunk that leaves its target unchanged, and a symlink ancestor that
  cannot write outside the root.
- Failure paths covered by unit tests: malformed hunks, unsupported modes,
  binary sections, no-clobber refusal, rooted path escapes, a symlink in
  place of the root, missing ancestors and mode preservation. Bun's
  `patch.test.ts` fixtures add hunk counts that disagree with the body
  (refused), an empty context line without its leading space (applied) and a
  CRLF patch (refused); those outcomes were checked against XSH `88c37ad`. Fault-site
  sweeps over publication live in `libs/rootfs/tests/publication_test.zig`.

## Known differences from XSH

- XSH reads patch paths and diff inputs as host paths with UTF-8 validation;
  this library takes caller-supplied bytes and descriptor-relative paths. A
  caller that needs XSH's path literals must validate them before calling.
- XSH sets the final mode with `fchmod` after writing, so the umask cannot
  change it. Publication creates the staged file with the requested mode, so
  an unusual umask can further restrict it. The executable bit and `0o644`/
  `0o755` cases are covered; exact bit preservation under an arbitrary umask
  is not.
- XSH's patch parser accepts quoted git paths and email preambles from
  `git format-patch`. This layer splits the `diff --git` line on spaces using
  the longest common suffix and does not decode C-style quoted names.
- Input files are bounded to 64 MiB. XSH reads them without that cap.
- The donor's cancellation flag, work cap, three-way merge, refinement,
  colour and word diff are exposed through `parallax` but are not wired into
  the XSH-facing functions.
- The donor's six shakedown property tests are not run here: this tree pins a
  different shakedown API. The reference corpora and seeded contract cases
  are run instead.

## License

MIT; see `LICENSE`. The donor's README and design notes are included under
their original names.
