# BPOZ-291 exact selected-lower unit-only proof driver

Inert review source: exact candidate `517f18cb5499336c7d56f305d6755e08c5480602`, tree `ed8aa2cffc080591d4df7f70a8341f1ab0b54fc5`; exact original reference `b29303014216eda9e3ec3625f37d1b89d9003c34`. Frozen actual probe `1c2730dfe47dafba3eff777cad0a39dea816ce76`; actual application source remains untouched. This driver builds only one in-process native unit executable from the actual app dependencies, runs no shipping interpreter, no worker or XSH scripts, no runtime coverage route, no canonical selection/pin/ratchet. No CI activation in this commit.

## Frozen driver bytes

| Path | Git blob |
| --- | --- |
| app-build.zig | `16f62820b733e38debe8c24aadfe07735f90f43c` |
| selection.json | `901ddf8e5bccad258aa913ae315885414a4931c7` |
| prepare.py | `51499b124ee51f8bfb9f65815323892480df6c49` |
| validate.py | `08dbb1aa07eb0b92db31d780b16efbfbe9c7d483` |
| workflow.yml | `a74e77318c0f92029c9e8a14e86a807906f19a2d` |
| selected_ir_root.zig | `cc0c184b7f462f9e88bccbc116830c9cfe847668` |

Paths are all under `.github/proof/scratch-denominator/selected-lower-driver/`. Overlay one additive build step, preimage `468e2404e827ccf3b65becdce75c5677fea2eb99`; wrapper imports only unchanged original probe and `posix-regex`, following the established actual standalone scratch root C-shim linkage. Source overlay exact five paths; source manifest exact 19 keyed entries and pinned original two fixture bytes. Pinned native Zig archive `ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335`, compiler `54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35` (0.17.1), static AMD64 Linux musl ReleaseSafe, `native_tests=false`, one compile/install test artifact.

Actual source unit names (strict denominator *2 named + 1 existing anonymous*, no extra or generic skip):

- `selected_ir_probe.test.original selected coverage actual lowerer and verifier admit both independent preparations`
- `prepared_cache.test.coverage program digest binds code operands full tables and function ranges`
- `zxsh.test_0`

## Evidence discipline

Build artifact retained and hashed before any unit execution or validator. Early upload of exact binary, SHA, ELF, installed/retained canonical identity and source manifest occurs before direct; later raw artifact upload always retains exact source overlay, fixture bytes, statuses, compiler/direct output and defined symbols, even on red. The actual named binary is never executed until a separate pre-run validator has checked compiler identity/actual argv/root/filters/build-options, no shipping product/test_paths/run graph, installed/copy real non-symlink paths and binary SHA, static AMD64 ELF, unchanged source and exact **defined test-function symbol multiset** (2 named plus zxsh.test_0) from actual `nm -a --defined-only`. After admission, run the same retained binary once in isolated ordinary private workspace, never the shipping product. Post-run repeats graph/symbol/source/binary identity and exact 3/3 outcomes. Any red retains binary and raw receipt; no retry, relaxed denominator or unverified actual execution.

Local proof-driver checks only: exact source/fixture blob and SHA readback, one additive app build hunk, Zig AST, YAML/bash/Python syntax, strict outcome parser one positive/eight negative controls, JSON duplicate key refusal. Independent tiny native ReleaseSafe compile-only nontrivial symbol calibration gave exactly two selected named test symbols and one imported anonymous, excluded unrelated test; binary SHA-256 `8defed34c38e905211542ce8ffe81c67571c5238efbf7a3f6fcce60e271c42eb`, exact symbol list SHA-256 `88af5d264fe9bede61de32cd79c71d652654293d52b35afa085ab04da219e659`. A separate compile-only identical-no-op calibration coalesced all three test functions into one symbol, correctly unacceptable under exact pre-run guard; no calibration binary was executed. The actual selected application symbol/IR shape remains unexecuted and held. No use of strings or weaker symbol fallback.

Unique future trigger (root authorization required): `refs/heads/proof/zxsh-selected-lower-unit-517f18cb`; copy exact workflow blob `a74e77318c0f92029c9e8a14e86a807906f19a2d` to `.github/workflows/zxsh-selected-lower-unit-517f18cb.yml` with no other active change. Workflow only accepts attempt 1. Early artifact `zxsh-selected-lower-compiled-unit-<run>`; final `zxsh-selected-lower-unit-<run>`. Peer review passed source/fixture/known C shim and exact pre-run identity/retention scope. Actual full native test gate must pass before any worker/runtime work.
