# BPOZ-331 actual native-artifact shadow replay

- #217 merged a07d7a84c503e6099de165be6060439abe3bd890; passed run 52234235206, synthetic checked merge revision a2b426bd479c844732cbd0cea6003295b67cc973 (artifact records and invocation identities refer to that actual revision).
- Combined artifact 18025862894, exactly 59,225 bytes, SHA256 67a35d4385120ac27a68bea8d92d9fd9b54a24e70f59d322ec8b6ddc53c28773, independently downloaded/verified. All 66 unique ZIP entries passed CRC, safe relative path and bounded-file checks.
- Exact donor source blobs at the checked synthetic revision: `check_sharded_record.py` 2da79a4e980d4296258f8b9f00a6ad64b8ca0c73; `check_record.py` 723930429f5318201558a6e2787c9145744fbbac; registry.tsv 8ac649ad80cec435f4f0a8e494a6420a17ae9b00. Actual local copies matched all three Git hashes.
- Candidate `check_record.xsh` c63ed7fd57f110ed39cfd6ab565a1d5a1237b3e1; shared payload b5b9ca7c630787a8087bd8416c14202d3a6f3837; `check_sharded_record.xsh` aba137eef776cb8704289c59a10c4c4daa4b2e50 exact tested source; published XSH b293 binary SHA256 4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f, experimental diagnostic ZXSH 5ede binary SHA256 85fab28c92d4d875ac0fd361abc8efed91ea7b90073271fa2d506068744fb0b8 both independently verified.
- Three validators (actual historical Python, published XSH, diagnostic ZXSH) ran successfully for each target's real artifacts, with `QUALIFICATION_ARCH=amd64/arm64` and exact synthetic revision. Exit zero and stdout byte-identical for both targets. No stderr.

```text
actual native amd64
check-sharded-record: 9 shards passed with every required profile and test lane exactly once
actual native arm64
check-sharded-record: 10 shards passed with every required profile and test lane exactly once
amd64: 9 native shards, 11 distinct profiles, 3 actual receipts, 26 distinct structured lanes
arm64: 10 native shards, 11 distinct profiles, 3 actual receipts, 26 distinct structured lanes
```

This is actual native producer artifact shadow replay, not a claim that the diagnostic ZXSH validator itself ran on ARM64 (both validators executed on the X86-64 verification host, validating ARM64-produced receipts). It complements the 49 synthetic paired sharded cases and 93 single-record cases. Python remains the active caller; switching requires explicit integrated native compatibility review and preservation of structured+legacy shadow as applicable. No Python or CI caller changed here.
