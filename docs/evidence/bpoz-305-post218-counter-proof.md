# BPOZ-305 detached post-218 graph diagnostic

**Staged only. Do not activate until the coordinator verifies both required fresh exact native checkpoints and actual runner capacity.** This is not a production change, current promotion receipt, or timing measurement.

- Frozen baseline source 8dbf435a7395f410bd80535aa3b8144b60ff22da, tree `6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887`. The entire apps/zxsh subtree is byte-identical to a0989 (`5e5761f06feee5e1999771d5e2f634a74e840564`), including the original IR enum and lifecycle sites.
- Exact diagnostic overlay 46335fec777d06bba18ba027c05fcf4219469b48, tree `f1f4cfd6c3d4b7e9bd3326ee14d699c7c1a9ac6b`: only root build.zig and the net prior counter paths apps/zxsh/build.zig, apps/zxsh/src/eval.zig, apps/zxsh/src/eval_counts.zig. Same exact previously tested source blobs (package build `00ae6fe8b5026051a8a2c3ba8f467fa54b1d2376`, evaluator `038b098b5698ed883353b84dd17612acfc959e69`, counter module `8fe0c503934da9e4d758399b77e77e3f69b2dd54`; IR `d9291f818e9e2ae2e08e9eb478828042a70813b0`). prep_profile is unchanged. Old exact ON/OFF leaf controls and lifecycle receipt remain on dot/bpoz-305-eval-counters-diagnostic.
- Root diagnostic-only `-Dzxsh-eval-counters=true` affects only the install dependency consumed by zxsh-build. Default-off follows the exact preexisting dependency construction. Endings, parity, cross, experimental and other graph paths keep their old dependency calls. Flag is absent in default-off arm.
- Reuse actual baseline artifact 18027959571, run 52243238517, head a6bb58b5d8e21afa5e6d8c5df3168ee16765ac59, size 53,560,994, SHA-256 `17ecf9b601db66ce650fc5c03c6a0227ca3723ae9636e4279becabc65e6f1741`. Re-check exact archive/member names, recorded baseline tree/revision/native-tests/ReleaseSafe/static-musl/build status, and fixed three product hashes from the authenticated receipt. It is graph-build evidence, not native qualification. Reuse exact source-reference archive 17962940897, SHA-256 `5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5` only to restore the pinned reference worktree and binaries in the same baseline graph environment.
- Two new overlay builds only, independently checked-out exact sources, same original graph path `/srv/bpoz-q/bpoz`, ordinary UID/GID 1000, clean arm-specific HOME, native-tests=true, x86_64-linux-musl ReleaseSafe and controlled baseline source-revision stamp. Distinct actual source tree/revision receipts; stamp is deliberately controlled and not a provenance substitution. Pinned launcher verifies Zig 0.17.1 full payload. No third baseline build, no alternate direct-package profile, no full native suite. Same b293 image digest for ABI and compact functional controls; no host sysctl or additional distro package install needed for these compact controls. Record exact image/runtime tools/host and every arm command/status/hash; fixture is owned/pruned by exact runner label.
- Existing static-musl verifier and actual ELF .text SHA-256 comparison gate for baseline/off. Mismatch means hold strong feature-off-codegen claim, not discard legitimate functional evidence. Run prior exact controller cases (12 two-size ordinary controls, deadline, TERM, raw trace, coverage; compare all arm status/stdout/stderr/trace/coverage, require exclusive count output only in ON and repeat ordinary counters equal). No timing from instrumented builds; no public fuel knob was identified in exact evaluator. Additional native promotion and quiet matched-product timing are separate.
- Local staging validation: bash syntax, Python section/controller AST, YAML one-job/exact inert trigger/permissions all actual pass. No source compilation or hosted run at this revision during staging. Driver SHA-256 `b4dfddefadb3ca89625b26d6f9bd566fd7df8561053cc6d4851895c793e32fe5`, controller `896b1370f726bdb871cbfed58ef807a885f160828f483f26de2a2ede1a88dd02`, section verifier `d9408f8d6dec07b57f12181f49b232acc2cab024375c9e7d73829381243c39d9`; workflow `bf7ee075b0465482bf754c92110f4e33ae30a1142f5996c4295333f8ba0fe534`.

Coordinator activation ref (not created): `dot/bpoz305-counter-post218-activate`. A failed gate is retained, never transformed into performance or production success. No changes to active proof branches, source pin, catalog or main.

## Corrected proof (independent of the Int-store experiment)

The earlier exact counter proof failed; preserve the [actual negative and partial observations](https://github.com/joshuarli/big-pile-of-zig/commit/f61b4b7683496901a75819090ffe3cbeebb437f0). Both fresh overlay arms remain exactly `46335fec777d06bba18ba027c05fcf4219469b48`, unchanged baseline and XSH reference archives. Coverage discovery scans the working tree, not only the selected script; the original shared work directory also includes loops and top-level declarations, and the original coverage fixture itself uses a list literal outside the admitted subset. The old fixture remains an exact baseline/off/on expected exit-2 refusal (no coverage/count artifact). A separate multiline scalar test runs in an isolated cwd with only that script; it must be positively admitted and produce matching coverage and ON coverage counters. The 12 ordinary repeated controls, deadline, TERM, raw trace, native ABI and strict default-off `.text` gate remain unchanged.

Retain both actual native overlay products, raw hot-symbol byte identities and unnormalized GNU objdump disassembly against the exact baseline. No claim of equivalence when any symbol differs or is unavailable. The observation step retains its failure on whole .text mismatch even if all behavior controls pass. Uploads and disassembly run after failed observation, subject to successful exact builds; these products are diagnostic, never release artifacts.

Distinct one-job activation `dot/bpoz305-counter-corrected-activate`; no main/ref/pin update, no timing. The separate uninstrumented optimization source is not part of this build.

## Corrected run 52439429593: coverage fixed, OFF code equivalence rejected

Actual two native overlay builds, static ABI, all 17 behavior cases and 63
arm outcomes completed. The old coverage case refuses identically in all
three products (exit 2, exact stderr), while the isolated admitted test
exits 0 with identical actual coverage and nonzero ON path (7) and mark (3)
counts. No additional semantic hold. Independently verified all outcome
ledger entries against raw streams, source and input hashes, and the three
actual product ELF bytes against their recorded product/section digests.
The job still fails the deliberately retained strict OFF .text gate.

Artifacts independently authenticated:
- Compact receipts and raw disassembly #18110193896, 1,527,002 bytes,
  SHA-256 `b15742452f4efd0e33afaf1ad6a21233206516b4681f29c606dba8740e5069e1`.
- Actual immutable OFF/ON native products #18111123037, 107,083,713 bytes,
  SHA-256 `34f7347f688395b87157b420184ba19d01a717b8ed28fdb0ebf5ebbc252e674e`.
- Original baseline archive #18027959571 independently verified again.

The OFF .text hashes and sizes reproduce the prior failed run exactly.
Across all defined STT_FUNC names in .text, the sole name whose function
size changes is `eval.Machine.runInstructions` in both products:

| Symbol | ZXSH bytes baseline → OFF | ZXSHT bytes baseline → OFF |
| --- | --- | --- |
| Whole .text | 14,677,465 → 14,677,449 | 17,293,641 → 17,293,625 |
| runInstructions | 155,055 → 155,036 | 154,680 → 154,658 |
| release | 7,500 → 7,500 | 7,500 → 7,500 |
| share | 402 → 402 | 402 → 402 |
| checkWorkerStopAt | 1,168 → 1,168 | 1,168 → 1,168 |
| checkWithin | 183 → 183 | 183 → 183 |
| transferOutward | 308 → 308 | 308 → 308 |
| transferToGlobal | 110 → 110 | 110 → 110 |

The dispatcher is genuinely different machine code, not just differing
debug data or relocated addresses. GNU objdump counts 29,641 → 29,639
instructions (ZXSH), 29,579 → 29,577 (ZXSHT). For example the baseline
ZXSH block following 0x194000e starts `cmp $0x135,%ebx`; OFF at 0x1940013
starts `cmp $0x60,%ebx`, and the latter comparison block occurs in
baseline at 0x19401fe. Actual code block layout and register choices are
perturbed. The same-size zxsht eval.run also has a `cmpb $0x1` / `jne`
vs `testb $0x1` / `je` pair in otherwise similar instruction sequences.
Raw disassembly is preserved; do not claim CFG equivalence based on
addresses or aggregate size. `checkWithin` raw bytes match.
`share`, `transferOutward`, `transferToGlobal`, and
`checkWorkerStopAt` have equal instruction text after provisionally
removing explicit symbolic target addresses; that is not a broad binary
equivalence proof. Release has the same size and instruction count but
a renamed anonymous constant reference. Helper .text is exactly equal,
though its full OFF binary changed in this independent build.

No further graph rebuild to chase compiler layout absent a concrete
fix. Keep this experimental counter source separate from the product.
Do not claim zero-overhead OFF or use ON for speed comparisons. The
separate Int-store experiment uses exact uninstrumented baseline and
independently built source variant, not these counter products.
