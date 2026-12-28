# BPOZ-331 structured-primary successor

Separate candidate branch from the already independently qualified structured+legacy shadow; previous source and evidence remain intact. Exact Python structured-primary donor 300d09d2ef1e769c1df19551d912f1e051de518b (includes retention of regular-file log artifacts without parsing their contents). Donor `check_sharded_record.py` blob cc8d92b02699b26514314e33aa838a7c2c0c2ef7, SHA256 e8be347705741a38c4b1833a43d7f761310f291c128a5b8577eb873b5d9218c2; `test_check_sharded_record.py` blob 10a53993fbe46647650caa689ef6537819d0417e, SHA256 58cac300f1b1374337c8193046cb7892d97ca397e7c0362f4f13821290a8edac. Registry remains exact blob 8ac649ad80cec435f4f0a8e494a6420a17ae9b00.

Only two source files differ from prior qualified XSH shadow (from 356 to 313 physical lines in sharded validator). Exact code-only successor commit 1c22b902124f0af5de662ab07c608460c00600e8:
- `tests/gates/linux/check_sharded_record.xsh` blob de301c7ccc1532cc8a95b3f2e64afc11f7997dc1, SHA256 54b4935bd43a9fe7b6b645224bc8c47fe3a725c0db322110ad32310fa4514e9b
- `tests/gates/linux/test_check_sharded_record_port.py` blob 88199247564ca65df059dea16c4fd69fb7a19d5e, SHA256 297383d3b2999ceb21aeb2e00f30b41080014931640ae55ff5578f9ec5ef4fa0.
The existing single-record CLI/shared payload module and prior Python callers remain unchanged. Removed all legacy presentation summary regex counting, log line reads and duplicate log-based lane decisions. Declared paths and actual regular-file retention still enforced, including missing/non-file logs and undeclared extra files. Structured evidence enforces strict receipt identities, runs, lane ownership, exact module/profile inventory. Prior strict malformed null target refusal remains intentional.

Actual published b293 and diagnostic5ede executable digests as in previous sharded-real-artifact receipt independently re-used. `xsht check` and full `xsht lint` of the three XSH source files pass with no findings. Exact unmodified single-record `test_check_record_port.py` 93/93 unchanged with both runtime products. Exact primary Python fixture corpus + extra controls + actual native artifact replay: **57/57 in both runtime arms** (114 successful runtime verdicts), 51 synthetic including directory and missing log path negatives, 6 actual-artifact controls. Raw `primary-controls.json` SHA256 e1b1f120b4a171d04a3ae42761e3d068a639256a1831ce88a61202a5a52cae10.

Reproduce on both pinned existing binaries, using verified extracted native combined artifact from #217 run 52234235206:
```text
python3 test_check_record_port.py PUBLISHED --zxsh DIAGNOSTIC
python3 test_check_sharded_record_port.py PUBLISHED --zxsh DIAGNOSTIC \
  --receipt primary-controls.json \
  --native-artifact-root EXTRACTED_COMBINED \
  --native-revision a2b426bd479c844732cbd0cea6003295b67cc973
```

Combined artifact previously independently verified SHA256 67a35d4385120ac27a68bea8d92d9fd9b54a24e70f59d322ec8b6ddc53c28773, exactly 59,225 bytes and 66 CRC-safe paths. Actual native-produced AMD64 9 shards / ARM64 10 shards, each 11 profiles/26 structured lanes. Verified all three validators (Python primary, published XSH, diagnostic ZXSH) on pristine actual tree, then on an independent copy with every presentation log replaced by arbitrary text containing misleading duplicate lane names and *invalid UTF-8* (all still pass, identical stdout). Finally mark an actual structured execution run cached in that same copy (all three refuse with the same exact diagnostic). Both runtime arms run on the AMD64 verification host; imported ARM64 data originates from actual ARM64 producer jobs. No original artifact bytes edited; no Python caller switched; no claim that diagnostic ZXSH itself is a shipping product.

Integrate successor with the exact structured-primary Python donor only after native delivery/reference constraints. The prior shadow can still be replayed independently using its prior commit and actual-artifact evidence.
