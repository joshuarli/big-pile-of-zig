# BPOZ-18 focused generated-reference qualification

- Source tree and link revision: `7abd9d1b394a548e29559d563f3f44bd406c757c`.
- Candidate registration and consumer documentation: `88cd039e5dc803f7793f57d51a48a6d680ce273a`.
- Stable Zig 0.17.1 payload tree SHA-256:
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
  Exact BPOZ launcher (candidate-prefix payload verification; not a new archive install).
- Used the prebuilt native Linux x86-64 static-musl ReleaseFast docgen from
  BPOZ-336's baseline `fb9bca395a5b28b263c4e8b0976214c1878f8da9`,
  whose build commands and artifact observations are in
  `docs/evidence/bpoz-336-docgen.md` at `47a3b77d8c9d302695e6367aedb0aa14f6a18b24`.
  Binary SHA-256 `a6998ac6efc8cca006fbe23fd73db8ca2a5e50b2d9d7ea2d04dbfed10d86d08f`.
  Generator source had exactly two API spelling changes on the source tree
  above (path.resolve to path.resolveAlloc); the pinned stdlib defines
  `pub const resolve = resolveAlloc`. This is prebuilt docgen
  qualification, not a fresh compiler build.
- Full candidate root `build.zig` passed the pinned `zig fmt --check`.
  SHA-256 `71e6c3702a927a27d3db0417dda141d8abcd5797da2f31166f879687eee8af60`.

Run the independent archival harness with a fresh temporary directory and the
qualified static docgen:

```text
python3 verify.py <new-directory> <absolute-docgen-executable> 7abd9d1b394a548e29559d563f3f44bd406c757c
```

The harness is test-only, not a production tool or build dependency. It streams
the pinned source archive, identifies exported manifests independently of the
catalog, checks the catalog/library bijection, and directly invokes docgen
once per root. It checks exact revision/repository/root metadata, schema v1,
nonempty symbols, no diagnostics, and every symbol's line and repo-relative
source path. It also copies and byte-checks the two actual SQLite C reference
files. The final raw receipt and log are included, plus the preliminary
58-reference log that prompted eight additional independent donor roots.

Results: 52 actual export package directories, 51 primary Zig references,
15 secondary public module references, 66 nonempty JSON documents total,
33,158 documented symbols, 12,131,186 JSON bytes. All source links resolve
inside the pinned source, all diagnostic arrays are empty, and both SQLite
files match their source SHA-256:

```text
ec912bf38432fedde6afe48bab3ca45d9ade3001e5e2f1630ce48839408467f8  README.md
d6c84557261893439b341d2e6c35187ae3ea24fbfd843ad94616f72d89242b8c  sqlite3.h
6c80f379a7fa9a0569c6a2b2fc2c689497a39f94264e1aff7627445fdd929b1b  receipt.json
f03593862d08a201ab8e4ba57fc86c7043a5840748a09ded0105b1b37412d924  verify.py
```

The `docs` build step's installation graph remains unexecuted in this
focused environment. The harness validates generator inputs and output
coverage, not full build graph execution, hosted matrix results, a release,
semantic documentation of every Zig target, or user-facing performance.
Run the full `./zig build docs -Ddocs-source-revision=<source-commit>`
followed by the same output checks in the integration environment. No package
manifest, dependency graph, provenance record, production archive content,
or API surface was altered by the candidate.
