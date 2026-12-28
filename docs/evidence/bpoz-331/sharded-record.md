# BPOZ-331 sharded XSH validator shadow migration

Candidate only, no Python callers or CI changes. Base add05e15217afff09fb96133a831cdd0b03b6d7e (existing capabilities, image and single-record XSH candidates). The structured/legacy Python validator and fixture oracle are from exact #217 source 1b7be142dd114465baa9e29bde3decc263135907: check_sharded_record.py Git blob 2da79a4e980d4296258f8b9f00a6ad64b8ca0c73, test_check_sharded_record.py blob 713444aa8dd4aa655934dd3e046e19557b6d31f0, registry.tsv blob 8ac649ad80cec435f4f0a8e494a6420a17ae9b00. Integrate this candidate only with that structured donor or a reviewed compatible descendant. No Python source was modified.

## Actual native runtime checks (Linux x86-64)

- Published Rust XSH b293 executable SHA256 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f.
- Experimental diagnostic ZXSH 5ede5607 executable SHA256 85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8. Not a shipping qualification receipt.
- `xsht check check_record_payload.xsh check_record.xsh check_sharded_record.xsh` and full `xsht lint` on all three, no findings, exit 0 on published product.
- Unmodified `test_check_record_port.py PUBLISHED --zxsh DIAGNOSTIC`: 93/93 CLI contract controls, 29 exact legacy, 64 strict malformed, zero divergences across both runtimes.
- `test_check_sharded_record_port.py PUBLISHED --zxsh DIAGNOSTIC --receipt sharded-controls.json`: 49/49, both runtime arms, including all 25 existing positive/negative Python fixtures; 24 additional type/identity, hidden-path, rogue no-record shard, unknown architecture, CLI/env/path lexical and strict-target controls. 98 successful runtime verdicts; exact legacy stdout/stderr/status except one malformed decoder detail (same prefix, runtime-specific prose) and one deliberately stricter target refusal (see below).
- Raw `sharded-controls.json` SHA256 52866149ae5b6ba1231fd85038b8e8c443b73a8c0df2ee4a550629a7e3d5654c.

## Exact candidate source

- check_record.xsh Git blob c63ed7fd57f110ed39cfd6ab565a1d5a1237b3e1
- check_record_payload.xsh b5b9ca7c630787a8087bd8416c14202d3a6f3837
- check_sharded_record.xsh aba137eef776cb8704289c59a10c4c4daa4b2e50
- test_check_sharded_record_port.py 8f3fb01408924dba97738a06665a76bd46216f5d
- Exact source commit ad51e4719ce10fea20b8599e2d8f987dca6f4c63, all four Git blobs verified after push.

Structured contract enforces exact declared receipt fields, nonempty invocation identity, revision/target/profile checks, sequential integral run ids, accepted and uncached execution disposition, exact run kinds, no duplicate/missing references, required test execution (driver also permitted for fuzz-http), no unreferenced runs, exact required unit/fixed lane inventory and all 11 native profiles once. Legacy shadow retains exact log lane counts and nested run step, and compares each receipt inventory with its log; rogue and hidden receipt/log paths cannot contribute undeclared work. Native XSH CSV parser reads the exact TSV registry (equal row widths enforced, no manual quote handling); shared strict single-record parser rejects duplicate JSON keys and oversized/negative execution counts, as already qualified by its 93-case fixture. The candidate additionally refuses null/nonstring/empty target identity even without QUALIFICATION_ARCH, where Python previously accepted matching null target in both result and receipt. This is explicit fail-closed hardening, tested against legacy success. It does not make malformed Python records newly acceptable.

Before changing any caller or dropping legacy shadow: qualify the exact merged #217 producer plus both validators over actual native Linux x86-64 and ARM64 sharded artifacts; preserve all independent verification and negative controls. Same fixture is not evidence of native image coverage, full matrix qualification, or production ZXSH readiness.
