# BPOZ-302 passive checked applet CLI argument contract

This independently staged adapter complements the existing external flags
tranche. It does not alter the shared discovery/lint visitor, existing
coverage or profile changes, or the runtime CLI parser.

## Actual references and native parser evidence

Canonical target 6aa5a740ab1fb218bad6ec161c96edbfda9d99c8 and
experimental published b29303014216eda9e3ec3625f37d1b89d9003c34 have
byte-identical Rust signature rules (lint_command_signature.rs Git blob
1cbc5b4ff7bf6bd5840e9e1ff3c02288168abe8d) and checked CLI contract
argument parser (src/sema/check/cli_contract.rs blob
c8048214acd23cc9004e27bbf0a76451106e940d). The latter deliberately
turns every computed/default argument into a presence bit and runs
only the prepared command-line parser. Rust's applet signature requires
all arguments to be literal words before asking that parser.

Both actual pinned xsht products (6aa5 SHA-256
0ff6b21691ebf308fc036db54ca31915f60fc1f3eb64af1935e09b4791c7d5ab,
b293 SHA-256
8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7)
were run on the applet-configured lint cases, not on approximated
expected messages. Fresh verified Linux x86-64 musl ReleaseSafe ZXSH
built from exact 5ede56077bb4ad90232b7aa54f4775842647c6e4 was also
run as a CLI parser on empty effect-free fixture applets, or checked
without executing the deliberately unavailable computed default.
Candidate executable SHA-256
85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8,
candidate zxsht SHA-256
63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e.
Fresh rebuilt bytes are different from the historical candidate-second
artifact, so this is diagnostic evidence only.

Three original actual reports contain the case source/configuration,
argv, statuses, outputs with only case-root prefix normalization, and
original output SHA-256 receipts:

- oracle.json: 60 invocations, SHA-256
  3ff0e7a5a0ddb99f1f9532513f5c583cb088c1e8969ab7b698be1282e810bf43.
- extra-oracle.json: 45 invocations, SHA-256
  0c28c992ad54a6365c52e759e0c375a99dcf197cf872a5f63c10a8af408ed1ce.
- required-forms-oracle.json: 12 invocations, SHA-256
  920157a3fd883516a961f5f75381f1afca2a6955f1603d65a8adec0036966f69.

The first metadata attempts intentionally remain as invalid-source
negatives (an effect-clause spelling after metadata was not admitted);
the corrected metadata source in the second report is the actual
explicit short-alias/minimum control. Across the three reports
29 valid checked scalar CLI argument surfaces matched native direct
parser acceptance or the exact first rejection paragraph from both
Rust lint products: missing/extra arguments, unknown/duplicate options,
typed bad values and UInt boundaries, explicit aliases/minimum,
negative values, Path/Duration, help/terminator precedence, advisory
partial/stale versions, explicit positional names and required options.
Ordinary main, subcommand-only roots and invalid bodies also have actual
negative checker witnesses. Both reference lint products reject an absent
applet with status 2 and exact header
`xsht: [command-signature.toyctl] applet: <case-root>/missing.xsh: No such file or directory (os error 2)`.
Fresh candidate lint actually returns 0 on the invalid applet argv,
confirming that the missing lint route is separate from the native CLI parser.

The computed default fixture is `pure unavailable_default() -> Int { 1 / 0 }`
used by a CLI option. Omitted and explicit values pass both reference
linters and native check; the fixture is never directly executed.
Dynamic command/argument forms skip the whole applet check even when a
known preceding literal flag would be invalid. Source/config bytes are
unchanged.

## Adapter boundary

`command_applet_contract.load` checks source with purpose check and an
analysis receiver (not prepared execution cache), requires exactly one
checked root cli main declaration, verifies the root's indexed parser
metadata against the checked declaration's parameter names/types/default
presence/rest/forms/minimum and entry metadata, and copies only the
small parser binding contract into the caller's arena. No applet runtime
or computed defaults are evaluated. Native unsupported checker/lowering
or unmatched parser metadata is explicitly distinct from an applet that
the reference would reject.

`command_applet_arguments.Contract.argumentError` consumes verified
scalar metadata and optional literal arguments; any dynamic argument skips
the whole check. The existing native CLI parser is used exactly once with
discarded help/usage and an empty default-presence marker. Only the first
usage-error paragraph is returned to the caller. Invalid UTF-8/NUL and
unqualified parser domains are refused; list/rest parameter domains are
held pending separate witnesses.

Future integration should cache checked contracts within the actual
per-file project config lifetime, resolve applet paths relative to the
owned signature config directory, and report error/advisory findings
on the first argument's written span (or the complete command segment
span for no arguments), using the precise reference messages and no fix.
Do not run the applet to check a command and do not silently accept an
unsupported contract. All original flag-only controls must remain green.

This branch contains independent adapter source and focused test controls.
It does not enable applet lint selection before joining the existing held
external-flags integration. The checked loader adapter and combined native app have not been compiled/qualified yet. These actual parser and
reference observations are evidence for its boundary, not that the
unbuilt adapter or applet lint route already works.

## Actual focused parser qualification

The exact fleet launcher with verified Zig 0.17.1 x86-64 Linux musl
payload SHA-256
`aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`
actually executed
`zig test command_applet_arguments.zig -O ReleaseSafe -target x86_64-linux-musl`
with isolated caches and exact 5ede dependency blobs:

- cli.zig 2541d9118df496b799662b9c3f77c04a0c182685
- cli_form.zig 72d966a7f200837192bb3290941de6aa70cb7f7f
- ir.zig d9291f818e9e2ae2e08e9eb478828042a70813b0
- types.zig 3c0a3dbd8af8b3bb9e9d7121c6e15e1ae8dfca20
- ast.zig d02466868c6cd583533455c98a1efe6ecf7434ce
- source.zig 060555f25856acf3a21b6f0733771bf4fb2c5168

The exact argument leaf blob
56c5fd117ad8cff78700fb3c65b8fd3739a779c5 passed all five tests
(four authored scalar/metadata/required-form/passive-default test groups
and the transitive descriptor intern test). Log SHA-256
`db9f300bae3d950cd0a2b1afbab158b0f79afc98b0603ab4da672f9360476807`.
The pinned formatter's sole change is whitespace within a one-element
test array; applied exact formatter blob
80960c918a652d915c29450a4387359f9d1f9345 without changing semantics.

Exact checked loader adapter blob
7015ad3bd053b0ca57c528732e9f579113ddd105 passed pinned
`zig ast-check` with empty diagnostics and `zig fmt --check`.
The loader adapter's own checked-project tests and full lint integration
are still uncompiled/unqualified; the parser leaf receipt does not
establish them. No native app build or CI was triggered.
