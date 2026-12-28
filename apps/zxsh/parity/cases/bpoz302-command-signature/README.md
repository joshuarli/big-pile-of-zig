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
