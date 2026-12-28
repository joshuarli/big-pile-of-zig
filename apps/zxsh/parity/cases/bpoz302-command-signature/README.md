# BPOZ-302 external command-signature lint tranche

Exact pinned Rust b29303014216eda9e3ec3625f37d1b89d9003c34
policy is in `crates/xsht/src/lint_command_signature.rs`
(blob 1cbc5b4ff7bf6bd5840e9e1ff3c02288168abe8d) and
`crates/xsht/src/cli/files.rs` (d639dc9e8845a40398c7b1d6991af10df3093592).
Original unchanged Rust authored tests are in
`tests/xsh/lint-command-signature.xsh` (fd6203ef60337b57c49aa943fdc23b3f05798050).

The exact observed candidate partition (740d9ffe5b2155c60d6aba624c43b7a739c43bc7)
has two command-signature differences. The actual fresh diagnostic
candidate built from source 5ede56077bb4ad90232b7aa54f4775842647c6e4
and verified native binary 63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e
was compared against pinned published b293 native xsht binary
8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7.
All 48 original controls ran. Reference matched all 24 assertions; fresh
candidate matched 16/24, silently returning 0 instead of 1 on all eight
expected invalid-flag lint and lint-fix commands. Every invocation preserved
source and config bytes. Full normalized actual receipt and raw output
hashes: proof branch
`proof/zxsh-b293-command-signature-controls` commit
5e91ddad46c546c43066ddaa093c12409af24e59, report blob
0cf56bbc27768995d18fd45ec3c10105b8761626.

This independent branch implements the external flag-only signature shape.
It parses typed config through existing INI discovery, validates exact
required-key/completeness/unknown-key/shape-conflict conditions before
reporting, carries each file's nearest config into its actual AST lint
visitor, recognizes only a single written literal command word, and scans
literal arguments according to the pinned reference algorithm. Value flags,
attached operands, Unicode short clusters, positional-before-option,
`--` and dynamic barriers retain their meaning. Hard matching complete
signatures and advisory partial/stale signatures use the exact diagnostics
on whole written flag words, with no proposed edit or runtime tool lookup.
Default lint becomes active only with configured signatures and explicit
rule selection still filters ordinary findings.

An applet-based signature is a distinct checked CLI argument contract,
not a flag list. Such configuration remains valid for check, and selected
applet signature lint is explicitly refused as unsupported. No applet
execution, fake argument checking, fallback to Rust or weakening of other
lint rules is introduced.

The selected cases stage the eight original fixtures separately, and
include 21 supplemental actual b293 check/lint observations for malformed
configuration, literal/multipart boundaries, short clusters, attached
values, value-terminator order, default enablement and exact rule filtering.
See `reference-extra.json`. All fixture commands are source text only:
the paired harness invokes check or lint, never executes them. Leaf tests
cover policy/validation. The implementation is a source checkpoint; actual
native build, focused leaf execution, paired outputs and original unchanged
case qualification remain pending. No release or ratchet is claimed.

## Actual focused native qualification

The exact fleet launcher with verified Zig 0.17.1 x86-64 Linux musl
payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`
executed `zig test command_signature.zig -O ReleaseSafe -target x86_64-linux-musl`
with isolated caches. Exact leaf blob
`b81fbf795344d10b90ac0e44423777236eb774dd`; all 3/3 passed and
`zig fmt --check` succeeded. Actual test log SHA-256
`f28b9bc0d5768072e02ff429747be4d5e817eb3436f57f1084288490490dfae6`.

```
1/3 command_signature.test.signature config refusal precedence and exact advisory labels...OK
2/3 command_signature.test.preserve exact literal option transitions, bundles and dynamic barriers...OK
3/3 command_signature.test.short flags are Unicode scalars and value flags need not be separately listed...OK
All 3 tests passed.
```

Pinned `zig ast-check` returned 0 with empty diagnostic output for
all exact integration files: `xsht_discovery.zig`
d45b011f6d01b148f512d3ca14b8aef683381c8c, `xsht_lint.zig`
7194d3ea49190026cf46178f1f29e89b7242ad7d, `main_xsht.zig`
fce1c041c17b1bb111d290ed3b42e0cd773b7b0e.
Discovery formatter check passed; the large lint/main source files have
formatter drift outside this change. The newly inserted command visitor,
literal-word policy and check preflight hunks are byte-identical to their
pinned formatter output; unrelated formatting was deliberately not applied.

Supplemental actual reference report exact SHA-256
`4e623064360d912dbc443ffaedeeacd1963b8804ada35ae30cb2f6a193fbd317`,
Git blob f68d21b2108d89b1be0ac08d75bc76983093b8b8.

These are focused leaf and syntax controls only. The integrated typed
discovery/AST visitor/check/fix app and all 45 paired cases still require
an actual separately built native candidate, not an inferred green result.
