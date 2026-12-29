# BPOZ-302 scalar checked-interface qualification

This stage narrows the existing refusal for changed checked bodies using a
provable domain, rather than comparing only names or declaring unverified
complex changes equivalent. Both sides must pass the actual ZXSH checker.
Then, only a single paired source with no imports/extra candidate files
is eligible. Each declaration must be a pure scalar function whose body
is one literal or a reference to one of its own parameters. The structural
comparison uses explicit scalar annotations, parameter identities and body
shape, ignoring only source position. A private unary parameter-forwarding
identity can also erase its matching concrete parameter/return annotation;
this is the restricted proven concrete-to-inferred specialization rule.
Other inference, effects, structural/nominal types, CLI schemas, imported
sources, calls and changed body semantics retain the explicit unsupported
qualification result.

Actual canonical Rust xsht at
`6aa5a740ab1fb218bad6ec161c96edbfda9d99c8`, executable SHA-256
`0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab`,
executed all supplied original/candidate files under this fixture with:
`xsht check --compare-with original --candidate-root candidate candidate/main.xsh`.

- Reorder: status 0, two callables.
- Typed-to-inferred identity: status 0, one callable.
- Removed declaration: status 2, missing declaration and checked-body contract.
- Added declaration: status 2, extra declaration and checked-body contract.
- Export visibility: status 2, visibility drift plus entry checked-body drift.
- Explicit `--format json` with compare: status 2, incompatible-options diagnostic.

The `oracle.*` files preserve actual console bytes, except for substituting the
case working directory with `<cwd>` exactly as the existing paired runner
does. Exit status and all diagnostics are compared; no other normalization
is introduced. Empty opposite streams are recorded in the fixture receipt,
not duplicated as empty files. Neither source tree is rewritten.

These are canonical reference observations, not a native ZXSH build or
qualification. Complex cases and the other BPOZ-302 tooling discrepancies
remain open.

## Focused native leaf receipt

Pinned fleet launcher with verified Zig 0.17.1 x86-64 Linux musl payload
SHA-256 `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`;
`zig test scalar_contract.zig -O ReleaseSafe -target x86_64-linux-musl`
on implementation blob `221bf9ffe506233e84fbf25ac16f7dcab89bf043` passed 2/2
and the exact formatter output is blob
`0cb6c8cc87c7a3803e2eaf310b8b413f4594e26d`. These are leaf controls only;
the checked-project adapter and actual paired native executable are not
qualified by them.
