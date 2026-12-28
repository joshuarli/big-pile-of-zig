# BPOZ-330: actual test-lane execution receipts

The existing Linux aggregate validator remains mandatory. This tranche adds a receipt per selected test profile from the actual Zig Build graph. Test/driver Run steps reachable from the selected lanes (stopping at compile boundaries, not counting arbitrary code generation) are deduplicated by graph identity, forced to execute rather than use a Run cache hit, and the receipt publication step depends on all selected lane roots. The producer records accepted dependency outcomes, not raw test totals or individual test status curves. A skipped or failed dependency cannot publish a new receipt; a stale destination is refused. An invocation nonce, source revision, target and profile travel in both the structured receipt and the independent enclosing profile record. The existing human-summary lane and live netlink checks remain active.

Actual pinned Zig 0.17.1 x86-64 Linux musl fixture: two distinct native test executables, two test lanes, one shared execution. Cold and warm both ran both tests; warm compilation cached, test runs did not. The failure control exited 1 and produced no receipt; a repeated destination exited 1 despite both tests passing. Initial argument order exhibited a real Zig summary reuse/ordering issue (receipt root printed before test roots and left them as reused dependencies); switching the receipt step to the first CLI argument makes both legacy top-level names visible while preserving exactly two executions. The actual corrected summary and receipt passed the same validator's structured-vs-legacy lane check. This is a controlled fixture, not qualification of the full Linux matrix.

- Cold receipt SHA-256 `5c1d1d0ada33fa8879c40e54c060719961c05b398252fdfccfb0f67feb3f6173`.
- Warm receipt SHA-256 `f07d8d459b4774f458f5801f202ce54d6e8691f4ddf5fb62d9c6f46a2e7b2a72`.
- Corrected actual [receipt](bpoz-330-execution-receipt.json) SHA-256 `f3aaebf1389223eac196605892d1c6c980877d5ec96d59e9f14926b26b6e822a`, [summary](bpoz-330-execution-summary.txt) SHA-256 `5116488cd1acb6181e91b7cdc3bce6d2c30ac6e29e810132a9c5924b0da3e5ea`.

Reproduce from repository root (fresh receipt path):
```sh
./zig build --build-file build/qualification_receipt_fixture.zig \
  qualification-test-receipt test-unit-a test-unit-b -j1 --summary all \
  -Dqualification-lanes=test-unit-a,test-unit-b \
  -Dqualification-receipt=/tmp/bpoz-receipt.json \
  -Dqualification-revision=0123456789abcdef0123456789abcdef01234567 \
  -Dqualification-target=x86_64-linux-musl \
  -Dqualification-profile=fixture -Dqualification-invocation=fixture:one
python3 tests/gates/linux/test_check_sharded_record.py
```

The validator's synthetic adversarial suite also passed: duplicate/missing lanes and profiles, missing or truncated receipts, duplicate keys, stale revision/invocation/profile, cached/failed or malformed run, duplicate/missing run references, unreferenced runs, and mismatched lane membership. Legacy validator remains on through full native qualification and structured reconciliation. No new full CI was triggered.

Independent review found an actual negative edge: the legacy glob could count a required test lane moved out of a declared profile into an unrelated stray log, while the declared structured receipt/log were both reduced. The validator now accepts only the declared three profile logs and receipt paths. A targeted adversarial case removes a real lane from both proper surfaces, adjusts the run graph, then places the old log rows on an undeclared M2 log; it refuses. Extra receipt files also refuse. Producer explicitly disables foreign skip and requires a real test or registered fuzz driver; unsharded inventory deduplicates stdx. Synthetic tests and shell syntax passed again. Rerunning the exact native fixture on this final source passed two real tests from warm compile cache, rejected the planted failure with no receipt and rejected reused output path. The final [receipt](bpoz-330-final-receipt.json) SHA-256 `0ce2d6f917cf38361846f771a3b2cb17fb2461f1c6f10c9cdc966c6e3301e18e`, [summary](bpoz-330-final-summary.txt) SHA-256 `16f5c51efae4f7d49d434fcd69d0693809407d6fa4d2ec042885422db3385dde` passed the actual structured/legacy validation together. Full native Linux hosted matrix remains mandatory.

The structured inventory is also independently checked against required module and fixed-lane counts, rather than relying on equality with the legacy presentation to supply the global expected set. Direct no-log controls for missing, duplicate and unexpected structured lanes passed, together with the complete validator fixture suite. The legacy summary remains a separate shadow check through full native qualification.
