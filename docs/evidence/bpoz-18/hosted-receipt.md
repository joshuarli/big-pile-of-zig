# BPOZ-18 actual native root docs build and independently verified artifact

- Exact combined docs source `1d0242bb682fb687d68314ebbffd3d2e331018c6`
  includes the complete corrected BPOZ-336 integration candidate and the
  two BPOZ-18 files. Proof-only workflow commit
  `4cb343d815dbab8e2aa9c1fed4f5dbe5cde8a0e6`, not the tested source.
- Hosted native Linux AMD64 job:
  https://github.com/joshuarli/big-pile-of-zig/actions/runs/52227314574/job/161506833899
  completed successfully. Checkout matched exact source; bundled archive
  and launcher verified Zig 0.17.1 and the actual network-disabled root
  docs build succeeded (138/138 build steps).
- Qualification image ID
  `sha256:267df11f2e0e97b3d7827567c70d3694be1d1967190d4499c55cbaaf1a034939`.
- Artifact ID `18021963484`, exact combined source in artifact name
  `bpoz18-docs-1d0242bb682fb687d68314ebbffd3d2e331018c6`, size
  1,821,240 bytes, GitHub artifact digest
  `sha256:72d41dd8b57e92f8a8f372afc557d69a51fef05181faaa392038652e1e689323`.

Independently downloaded the artifact ZIP and checked the recorded byte
count and SHA-256 exactly. Checked ZIP CRCs, unique path-safe entries,
exact 68 generated documentation files (66 JSON + two SQLite reference
files) under 52 package directories, every file's actual bytes and digest
against the included manifest, all API metadata revision/repo/root,
schema, diagnostics, symbol counts and relative source links. The
artifact's actual execution also checked source path and line bounds against
the exact combined checked-out source, in the installed documentation tree.
The SQLite files match the earlier separate source hashes.

Total 33,158 symbols, 12,131,185 actual JSON bytes, 51 primary and 15
secondary references. The exact manifest and independent verification
script/receipt are included here, so the artifact digest and output
inventory remain durable without uploading another copy of the full ZIP.

This closes the focused root docs integration proof on the combined
candidate, not the merge or general fleet qualification; the ordinary
BPOZ-336 native gate and exact docs integration must land before ticket
closure.
