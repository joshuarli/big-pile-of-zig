# BPOZ-302 command-signature gap discriminator

The observed candidate-second partition from run 52219971823 /
job 161483351948 (source 5ede56077bb4ad90232b7aa54f4775842647c6e4,
reference b29303014216eda9e3ec3625f37d1b89d9003c34) classifies these two
unchanged Rust cases as `differ`:

- `tests/xsh/lint-command-signature.xsh::test_command_signature_checks_complete_and_incomplete_versions`
- `tests/xsh/lint-command-signature.xsh::test_command_signature_handles_absent_tool_and_no_configuration`

The adjacent `test_command_signature_stops_at_dynamic_or_value_arguments`
is not in this observed gap partition and is a preservation control. This
is an observed candidate-specific partition, not a claim about an older
qualification baseline or every current native test.

## Source diagnosis

Checked exact candidate blobs:

- `apps/zxsh/src/xsht_reference/lint.jsonl` (288873987ac86ef3d1768b34e2836e7aeb30f2d2)
  advertises both opt-in rules, `lint.command-signature` and
  `lint.command-signature-advisory`.
- `apps/zxsh/src/main_xsht.zig` (e369b50265dfad13d8c7983723a3b5771747fc80),
  lint `--only` parsing at lines 1129–1144 resolves names against that inventory.
  The per-file lint collection path at lines 1380–1406 already constructs
  `Discovery.keyedRules` and applies the ordinary finding filter.
- `apps/zxsh/src/xsht_discovery.zig` (ca1c85d51f1e8384ffc24ccf8f589864e1686b41),
  `KeyedRules` at line 10 and `keyedRules` at line 343 do not have
  a command-signature table. `validateLintConfig` only rejects invalid
  section names under the `lint.` prefix, so arbitrary
  `[command-signature.NAME]` sections can be parsed but are not interpreted.
- `apps/zxsh/src/xsht_lint.zig` (8dd24b1274e0e25c285e078b27bae8375d99965c),
  the generic AST visitor at line 1107 already receives `ast.Command` and
  `ast.Word`; its spliced-vector and command-literal checks have source spans
  but there is no command-signature reporting path. The existing
  `blocksLint` policy already makes both error and advisory warning findings
  exit 1. The exact configuration/diagnostic hypothesis still needs the
  actual diagnostic binary, rather than being asserted as a measured output.

A small native implementation, after candidate confirmation, should parse
the typed signature tables through existing INI discovery per checked source
file, use the actual command AST's literal word spans and splice/value
boundaries, and append the appropriate ordinary nonfixable lint finding.
Do not run a tool to learn its options. An absent executable must produce
the same contract diagnostic. Keep complete/pinned errors distinct from
partial or stale-version advisory warnings, stop at `--` and unknown dynamic
word boundaries, and consume configured value arguments including short
bundles and `--name=value`. No environmental tool probing or fallback to
Rust is necessary. Diagnose at exact written flag spans; never edit the
source or configuration in this rule.

The eight source/config controls in the adjacent JSON are transcribed
from pinned b293 test blob fd6203ef60337b57c49aa943fdc23b3f05798050.
The original tests also assert no suggested fix and identical bytes after
`--fix`. The rule inventory also mentions argument shapes: inspect the
actual reference policy before claiming the full config grammar. These
discriminators do not qualify every possible argument shape, malformed
signature table or config inheritance case.

No production source changes, pin changes or full native tests were made
in this diagnostic stage.

## Actual fresh diagnostic replay

All 48 invocations completed: eight authored cases × two products ×
`check`, `lint --only`, and `lint --fix --only`. The verified reference
binary was SHA-256
`8083ce60ddf32bf51e7036a4b2a30a996f99e1eebede9d4e1d82bdfced582fa7`;
the fresh native x86-64 musl ReleaseSafe diagnostic binary was
`63c8ea5fc53674f03b084cc3e8ab0ee9d92f9331aef6f235e72187049688077e`
from exact source 5ede56077bb4ad90232b7aa54f4775842647c6e4. This binary
does not have the same bytes as the prior observed candidate artifact.

Every reference invocation matched its pinned test assertions (24/24).
The fresh candidate matched 16/24: all eight checks and both lint variants
for valid, no-config, dynamic and value-flag cases. In the four invalid
complete/partial/stale-version/absent-tool cases, both lint variants
incorrectly exited **0** rather than **1**, with none of the expected
findings. All 48 runs left both input files byte-identical. This rules out
a general checker failure or config rejection and verifies the actual
silent-success regression hypothesized above.

The adjacent `bpoz302-command-signature-observed.json` preserves all
statuses, source/config digests, diagnostic headers/spans/labels, outputs
normalized only by replacing the actual case-root prefix, and original
raw output SHA-256 values. Exact report SHA-256
`8d25f69019466911975355b8ae15b244cabaa818835c4cc0611ed0724f05e796`,
Git blob `0cf56bbc27768995d18fd45ec3c10105b8761626`.
No fixture command or external tool was executed; all calls were to the
checker/linter. This is a concrete diagnostic gap, not canonical full
candidate promotion.
