# BPOZ-336 docgen output policy lint repair

- Previous PR #215 head `8764fc38c3726429399694f793b573be2a1ba4ca`.
- Failing hosted native linux-arm64-m3 job:
  https://github.com/joshuarli/big-pile-of-zig/actions/runs/52225516323/job/161501234276
  Checkout was merge commit `04ea37693de26419de436a2bdf41a57a63fc4fb5`
  (head above into `7abd9d1b394a548e29559d563f3f44bd406c757c`).
  Its first failure was four Z026 diagnostics caused by four empty stdout
  catches. The missing qualification artifact was a downstream failure;
  the lint step stopped subsequent tests in that job.
- Fix `d5d78f073c26db562b1b0c82d12f43aa2776ed2f`, exact `tools/docgen/src/main.zig` blob
  `d4b9e2f81cf0dc619e78c16e1fa943d29e61c3ef`. The previous blob was
  `cf2c9275ba56e30f21640e7b0f2378b70a73e511`.
  One explicit documented nonempty handler, with the same `catch return`
  policy as original stdx.stdio. No lint-rule suppression or exception.
- Linux x86-64 native static musl; exact repository launcher verified Zig
  0.17.1 payload tree SHA-256
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`.
  This is candidate-prefix verification, not a bundled archive reinstall.

Focused source subset came from the exact fix commit (docgen, cli, testingx);
stdx was absent for the docgen build and test. Both were ReleaseFast, with
the pinned launcher, `-j1 -Dtarget=x86_64-linux-musl --cache-dir LOCAL
--prefix OUT`. The package test step passed 28/28 (20 library + 8 CLI).
Pinned `zig fmt --check src/main.zig` passed. The independent CLI parity
harness compares with the original static-musl baseline from
`fb9bca395a5b28b263c4e8b0976214c1878f8da9`; all 12 output/status/artifact
comparisons matched byte-for-byte, including parser diagnostics. All five
`/dev/full` negative sink tests also passed: help/version/render status 0
(and identical actual HTML/JSON artifacts); invalid option status 2 even
when stderr cannot be written.

Separately, added the exact fix commit's ziglint and stdx source dependencies.
Built ziglint using the pinned launcher, native x86-64 musl ReleaseFast,
`-Dversion=0.9.0` (the supported version option for a source-only archive).
Ran the actual executable in `tools/docgen` with argument `src`: exit 0,
zero diagnostics. The exact previous docgen source negative control
returned 1 with all four Z026 cases reproduced; no other diagnostics.

```text
59386410c774e6be8d1a89c3bbf8227b7958101d765b9044f656819fb12b2713  docgen
e78e339e68e398ce6a66841e0636e73072740b35d9e1ef50adf1fef043c67954  ziglint
```

This is focused native Linux proof only. Full combined-tree hosted
qualification must complete on the corrected candidate. No live PR update
was made by this lane.
