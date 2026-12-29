# Qualification evidence map

This document is the authoritative account of what the XSH contract lanes in
this repository prove. It replaces the pilot framing of
`tests/xsh-contract/pilot_test.zig` with the committed registry
`tests/xsh-contract/registry.tsv`. The review of `4626b36e` found five claims
conflated; they are kept separate here:

| Claim | Evidence that supports it | Evidence that does not |
| --- | --- | --- |
| Implementation presence | A module and its build steps exist. | A registered case, a printed `PASS`, a green build summary. |
| Contract behavior | A required case's implementation-driving runner executed and its assertions passed. | A recorded observation matching a fixed string, a fixture comparison, a skipped or not-run test counted as passed. |
| Independent interoperability | A named external peer lane (`verify-ssh-peers.sh`, TLS conformance drivers, codec oracle lanes) ran against that peer. | A same-implementation loopback consumer or a milestone gate. |
| Native platform qualification | A lane executed on the named native target with the target, libc and compiler identity recorded. | An emulated build, a cross-compile, a skipped lane, or a recorded sample from another host. |
| Production approval | An explicit owner decision after the evidence above is recorded. | Any gate result in this tree, including a passing `verify`. |

A milestone status of `done` in `docs/roadmap.md` means its gate wiring exists,
not that every claim above is qualified. BPOZ-11 remains the owner's separate
native-crypto sign-off.

## Evidence sources

- **Fixture validation.** `scripts/xsh-oracle.sh check` reruns every committed
  `probe.xsh` against Rust XSH at the pinned baseline
  `88c37ad65c5261e6b0ca11ace62347496119a425` and compares stdout, stderr, exit
  status and listed effects byte for byte with `expected.zon`. This validates
  the fixture, not the Zig implementation. It is recorded separately as
  `fixture_validation` in `results.json` and as the `xsh-fixtures` lane.
  XSH writes its own executable path into some error messages; the oracle
  normalizes that path to `<xsh-bin>` before encoding, so a recording is
  portable across checkouts. The five `sys` cases whose probe prints
  `not-run: Linux-only observation normalized` are fixture-only: they compare a
  fixed string and are explicitly **not** required behavior coverage.
- **Behavior execution.** Each required case maps to one implementation-driving
  runner below. `verify` invokes that runner, requires a nonzero executed count
  parsed from real runner output, and records the count, skipped count and exit
  status. `testingx: N passed, F failed, S skipped` contributes `N + F` and
  subtracts lines printed as `not-run (...)`; build-summary lines of the form
  `+- run test N pass (M total)` and `N of M tests passed` are counted as well.
  A log that prints not-run and still returns success therefore contributes zero
  executed work and fails a required case. In addition, every replay test emits
  `xsh-contract: case <case> pass` only after its case's assertions succeed, and
  `case-status` requires that exact line for a behavior case. A module with
  other passing tests but a missing or skipped required case is reported
  `case-not-executed`, not `passed`.
- **Independent interoperability and native qualification** are separate named
  lanes, not derived from the fixture or behavior tables. See
  `docs/testing.md` for the SSH peer, TLS conformance and Linux container lanes.

## Registry contract

`tests/xsh-contract/registry.tsv` has one tab-separated row per case:
`case-path`, `origin`, `runner module`, `target`, `capability`, `mode`, `profile`.

- `origin` is the XSH source or pinned-oracle source the case was recorded from.
  It is duplicated from `case.zon` so a shell lane can read it; both
  `scripts/xsh-oracle.sh` and the Zig registry test reject a mismatch.
- A runner module of `-` means no implementation-driving runner exists for that
  case. A `behavior` case with no runner is a defect regardless of profile.
- `target` is `any`, an exact target, or a target family (`linux`, `macos`). A
  case outside its target is a real `skipped-target` outcome, not a pass.
- `capability` is `none` or a named capability gated by `BPOZ_CAP_*`. A required
  case whose capability is absent is `unavailable` and fails the readiness
  profile; a supplementary case is `skipped-capability`.
- `profile` is `required` for behavior coverage and `supplementary` for
  fixture-only recordings. There are 157 cases: 146 required behavior cases
  and 11 supplementary fixture cases.

`./zig build test-xsh-contract` asserts the registry covers every case, that
every origin matches, that the mode and profile counts are unchanged, and that
no required behavior case compares a fixed not-run marker. It also keeps the
digest and compress fixture-derived vector checks, which validate recordings
rather than implementation behavior.

## Readiness profiles and negative controls

`VERIFY_EXECUTION=native ./zig build verify` builds each required module lane,
runs the committed fixture registry with target skips recorded separately, evaluates every registry row and
writes `results.json`, `qualification.json`, `lanes.jsonl` and per-lane logs in
`zig-out/verify/run.*/`. The record is tied to the exact committed `HEAD`, the
host, the compiler's native target and version, and the caller's execution
attestation. A required case with no runner, no executed work, a missing
capability, or a failed runner makes `verify` fail. Existing unrelated lanes
remain in the run and keep their own failures visible; nothing is removed to
obtain a green result. The unfiltered `fuzz` lane has known unrelated compile
failures and stays a named extra lane; `verify` runs `fuzz -Dmodule=http` with
its process status propagated.

`BPOZ_QUALIFICATION_SEED=missing-runner` injects a required case with no runner
into the registry for one run and must make `verify` fail.
`tests/xsh-contract/negative-controls.sh` adds narrow controls for that case, a
fake not-run success that counts as zero executed work, an unavailable required
capability, a supplementary capability that legitimately skips, an
out-of-target case, and a real runner log that passes. Each control prints its
status as intended plus the accounting it relies on. The controls exit 0 when
every control behaves as intended and 1 when one does not; `verify` exits 2 on a
missing execution attestation, and 1 on a failed gate including an unknown seed.

## Continuous integration

On pushes and pull requests to `main`, `.github/workflows/ci.yml` runs
`make test-ci`: the eight logical native Linux `qualify` profiles on x86_64 and
arm64 runners, partitioned into per-profile CI shards with the offline copies
split across two shards and the test lanes split across three. On amd64 the
network test shard shares the compression shard's runner to reduce hosted-runner
slot demand; the logical lane still runs exactly once per architecture. It checks each
shard record's revision and compiler, then
a downstream evidence job proves that the shard union is complete and that
every required test lane succeeded exactly once before uploading the combined
records and logs. The arm64 M3 shard runs `make lint` before qualification, so
lint shares a runner already needed by the pipeline instead of occupying an
extra concurrent job slot; its compiler cache is kept outside the checkout so
the qualification copy and independent-cache proofs do not see it. The amd64 M2 shard compiles ZXSH for macOS after its qualification. The manually dispatched
`qualification-macos.yml` runs `make test`, the HTTP fuzz corpus, the negative
controls and full `verify`, then checks and uploads the evidence. CI evidence
alone does not grant production approval.

## Per-case map

The table below is generated from the registry. A dash in the runner column
means fixture validation only.

| Case | Origin | Implementation-driving runner | Target | Capability | Mode/profile |
| --- | --- | --- | --- | --- | --- |
| `compress/concat` | `tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | — | `any` | `none` | fixture/supplementary |
| `compress/concat/bzip2-cases/bzip2-concat` | `xsh@88c37ad:tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | `./zig build test-unit -Dmodule=compress` | `any` | `none` | behavior/required |
| `compress/concat/bzip2-cases/bzip2-levels` | `xsh@88c37ad:tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | `./zig build test-unit -Dmodule=compress` | `any` | `none` | behavior/required |
| `compress/concat/xz-cases/lzma-levels` | `xsh@88c37ad:tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | `./zig build test-unit -Dmodule=compress` | `any` | `none` | behavior/required |
| `compress/concat/xz-cases/xz-auto` | `xsh@88c37ad:tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | `./zig build test-unit -Dmodule=compress` | `any` | `none` | behavior/required |
| `compress/concat/xz-cases/xz-levels` | `xsh@88c37ad:tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | `./zig build test-unit -Dmodule=compress` | `any` | `none` | behavior/required |
| `compress/gzip-levels` | `tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | — | `any` | `none` | fixture/supplementary |
| `compress/gzip-name` | `tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | — | `any` | `none` | fixture/supplementary |
| `compress/zstd-levels` | `tests/xsh/stdlib/compression.xsh::test_compression_auto_detects_every_format_from_the_stream` | — | `any` | `none` | fixture/supplementary |
| `cpio/crc-corrupt-payload` | `xsh@88c37ad:crates/xsh-archive/src/cpio_reader.rs::CheckedBody` | `./zig build test-unit -Dmodule=cpio` | `any` | `none` | behavior/required |
| `cpio/crc-list-and-extract` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_tar_cpio_and_compression` | `./zig build test-unit -Dmodule=cpio` | `any` | `none` | behavior/required |
| `cpio/create-newc` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_tar_cpio_and_compression` | `./zig build test-unit -Dmodule=cpio` | `any` | `none` | behavior/required |
| `cpio/malformed-headers` | `xsh@88c37ad:crates/xsh-archive/src/cpio_reader.rs::read_meta` | `./zig build test-unit -Dmodule=cpio` | `any` | `none` | behavior/required |
| `cpio/newc-list` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_tar_cpio_and_compression` | `./zig build test-unit -Dmodule=cpio` | `any` | `none` | behavior/required |
| `csv/decode-malformed` | `tests/xsh/stdlib/codec-table.xsh::test_csv_rejects_duplicate_headers_widths_quotes_and_invalid_delimiters` | `./zig build test-unit -Dmodule=csv` | `any` | `none` | behavior/required |
| `csv/decode-records` | `tests/xsh/stdlib/codec-table.xsh::test_csv_decoding_headers_and_headerless_rows` | `./zig build test-unit -Dmodule=csv` | `any` | `none` | behavior/required |
| `csv/encode-records` | `tests/xsh/stdlib/codec-table.xsh::test_csv_columns_are_ordered_and_exact_for_every_record` | `./zig build test-unit -Dmodule=csv` | `any` | `none` | behavior/required |
| `csv/strict-utf8` | `tests/xsh/stdlib/codec-table.xsh::test_codec_table_dispatch_uses_strict_utf8` | `./zig build test-unit -Dmodule=csv` | `any` | `none` | behavior/required |
| `csv/tsv-formulas` | `tests/xsh/stdlib/codec-table.xsh::test_csv_formula_escaping_is_opt_in_and_tsv_uses_its_preset` | `./zig build test-unit -Dmodule=csv` | `any` | `none` | behavior/required |
| `datetime/calendar-utc` | `tests/xsh/stdlib/time.xsh::test_time_calendar_round_trip` | `./zig build test-unit -Dmodule=datetime` | `any` | `none` | behavior/required |
| `datetime/duration-epoch` | `tests/xsh/stdlib/time.xsh::test_time_module` | `./zig build test-unit -Dmodule=datetime` | `any` | `none` | behavior/required |
| `datetime/locale-c` | `tests/xsh/stdlib/locale.xsh::test_locale_c_metadata` | `./zig build test-unit -Dmodule=datetime` | `any` | `none` | behavior/required |
| `datetime/numeric-long-double` | `tests/xsh/stdlib/numeric.xsh::test_numeric_long_double_prefix_and_range` | `./zig build test-unit -Dmodule=datetime` | `any` | `none` | behavior/required |
| `datetime/timezone-dst` | `tests/xsh/stdlib/time.xsh::test_time_calendar_timezone_and_dst` | `./zig build test-unit -Dmodule=datetime` | `any` | `none` | behavior/required |
| `digest/blake2b` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/blake3` | `tests/xsh/stdlib/hash.xsh::test_hash_sha3_shake_sm3_and_blake3_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/bsd` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/crc` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/crc32` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/crc32b` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/crc32c` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/md5` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha1` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha224` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha256` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha256-empty` | `tests/xsh/stdlib/hash.xsh::test_hash_verify_file_policy` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha3-256` | `tests/xsh/stdlib/hash.xsh::test_hash_sha3_shake_sm3_and_blake3_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha384` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sha512` | `tests/xsh/stdlib/hash.xsh::test_hash_digests_checksums_and_digest_methods` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/shake128` | `tests/xsh/stdlib/hash.xsh::test_hash_sha3_shake_sm3_and_blake3_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/shake256` | `tests/xsh/stdlib/hash.xsh::test_hash_sha3_shake_sm3_and_blake3_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sm3` | `tests/xsh/stdlib/hash.xsh::test_hash_sha3_shake_sm3_and_blake3_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `digest/sysv` | `tests/xsh/stdlib/hash.xsh::test_hash_streaming_algorithm_vectors` | `./zig build test-unit -Dmodule=digest` | `any` | `none` | behavior/required |
| `dirs/home-fallback` | `dirs-sys-0.5.0/src/lib.rs::home_dir` | `./zig build test-unit -Dmodule=dirs` | `any` | `none` | behavior/required |
| `dirs/project-naming` | `src/runtime/eval/lowered_run.rs::lowered_project_root` | `./zig build test-unit -Dmodule=dirs` | `any` | `none` | behavior/required |
| `dirs/user-dirs` | `src/runtime/eval/lowered_run.rs::lowered_user_root` | `./zig build test-unit -Dmodule=dirs` | `any` | `none` | behavior/required |
| `dirs/xdg-edge-values` | `src/runtime/eval/lowered_run.rs::lowered_project_root` | `./zig build test-unit -Dmodule=dirs` | `any` | `none` | behavior/required |
| `extract/bad-gzip-checksum` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_reports_missing_trailers_and_damaged_compression` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/collision-refuse-replace` | `xsh@88c37ad:crates/xsh-archive/tests/extract.rs::destination_collisions_publish_nothing_unless_replace_is_requested` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/corrupt-tar-trailer` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_reports_missing_trailers_and_damaged_compression` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/entry-budget` | `xsh@88c37ad:crates/xsh-archive/src/budget.rs::Budget::count_entry` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/hardlink-strip` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_strips_tar_hardlink_targets_like_their_names` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/link-policy` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_extraction_policy_and_budgets` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/output-budget` | `xsh@88c37ad:crates/xsh-archive/src/budget.rs::Budget::charge_output` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/tar-gzip-extract` | `xsh@88c37ad:tests/xsh/stdlib/archive.xsh::test_archive_tar_cpio_and_compression` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `extract/unsafe-names` | `xsh@88c37ad:crates/xsh-archive/src/extract.rs::normalize` | `./zig build test-unit -Dmodule=extract` | `any` | `none` | behavior/required |
| `http/pool-bound-rejection` | `tests/xsh/stdlib/net.xsh::test_net_transport_rejects_invalid_shapes` | — | `any` | `none` | fixture/supplementary |
| `http/pool-options` | `tests/xsh/stdlib/net.xsh::test_net_transport_http_contracts` | — | `any` | `none` | fixture/supplementary |
| `ini/decode-continuation` | `tests/xsh/stdlib/ini.xsh::test_ini_decode_encode_and_files` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/decode-dialect` | `tests/xsh/stdlib/ini.xsh::test_ini_common_dialect_preserves_case_quotes_comments_and_strings` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/decode-errors` | `tests/xsh/stdlib/ini.xsh::test_ini_duplicate_and_conflicting_names_fail` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/encode-errors` | `tests/xsh/stdlib/ini.xsh::test_ini_encode_rejects_unrepresentable_names_and_values` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/encode-ordering` | `tests/xsh/stdlib/ini.xsh::test_ini_encode_orders_globals_then_sections_and_preserves_names` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/encode-quoting` | `tests/xsh/stdlib/ini.xsh::test_ini_encode_quotes_and_continuations_roundtrip` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `ini/write-read` | `tests/xsh/stdlib/ini.xsh::test_ini_decode_encode_and_files` | `./zig build test-unit -Dmodule=ini` | `any` | `none` | behavior/required |
| `json/decode-escapes` | `tests/xsh/stdlib/json.xsh::test_json_decode_type_patterns_and_public_boundaries` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/duplicate-nested` | `tests/xsh/stdlib/json.xsh::test_json_codec_rejects_duplicates_and_preserves_numeric_boundaries` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/encode-all` | `tests/xsh/stdlib/codec-sequences.xsh::test_codec_sequences_encode_one_table_header_and_preserve_keysets` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/encode-sorted` | `tests/xsh/stdlib/json.xsh::test_json_record_keys_are_sorted_in_every_encoder` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/lines-recovery` | `tests/xsh/stdlib/codec-sequences.xsh::test_codec_sequences_recover_json_lines_and_csv_records` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/numeric-boundaries` | `tests/xsh/stdlib/json.xsh::test_json_codec_rejects_duplicates_and_preserves_numeric_boundaries` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `json/syntax-and-depth` | `tests/xsh/stdlib/json.xsh::test_json_codec_rejects_duplicates_and_preserves_numeric_boundaries` | `./zig build test-unit -Dmodule=json` | `any` | `none` | behavior/required |
| `net/dns-explicit-server` | `tests/xsh/stdlib/dns.xsh::test_dns_explicit_server_transport` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `net/dns-invalid-arguments` | `tests/xsh/stdlib/dns.xsh::test_dns_module_rejects_invalid_arguments` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `net/dns-localhost-resolver` | `tests/xsh/stdlib/dns.xsh::test_dns_resolves_localhost_through_the_host_resolver` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `net/dns-mock-lookup` | `tests/xsh/stdlib/dns.xsh::test_dns_module_with_mocks` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `net/pool-bounds` | `tests/xsh/stdlib/net.xsh::test_net_transport_http_contracts` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `net/scheme-admission` | `tests/xsh/stdlib/net.xsh::test_net_transport_rejects_invalid_shapes` | `./zig build test-unit -Dmodule=net` | `any` | `none` | behavior/required |
| `patch/apply-unified-and-escape` | `tests/xsh/stdlib/patch.xsh::test_patch_apply` | `./zig build test-unit -Dmodule=patch` | `any` | `none` | behavior/required |
| `patch/diff-unified-context` | `tests/xsh/stdlib/diff.xsh::test_diff_unified` | `./zig build test-unit -Dmodule=patch` | `any` | `none` | behavior/required |
| `patch/git-rename-and-mode` | `src/modules/patch.rs::apply_git_extended_headers` | `./zig build test-unit -Dmodule=patch` | `any` | `none` | behavior/required |
| `patch/reject-hunk-unchanged` | `src/modules/patch.rs::tests::a_failed_patch_keeps_earlier_outputs_and_later_targets_untouched` | `./zig build test-unit -Dmodule=patch` | `any` | `none` | behavior/required |
| `patch/symlink-ancestor-escape` | `src/modules/patch.rs::tests::a_symlinked_ancestor_is_refused_and_nothing_outside_changes` | `./zig build test-unit -Dmodule=patch` | `any` | `none` | behavior/required |
| `posix-regex/bre-extensions` | `xsh@88c37ad:src/modules/regex/posix.rs::musl_bre_extensions_and_byte_classes` | `./zig build test-unit -Dmodule=posix-regex` | `any` | `none` | behavior/required |
| `posix-regex/byte-captures` | `tests/xsh/stdlib/regex.xsh::test_regex_bytes_capture_offsets_and_unmatched_groups` | `./zig build test-unit -Dmodule=posix-regex` | `any` | `none` | behavior/required |
| `posix-regex/errors-and-offsets` | `tests/xsh/stdlib/regex.xsh::test_regex_bytes_capture_empty_matches_and_errors` | `./zig build test-unit -Dmodule=posix-regex` | `any` | `none` | behavior/required |
| `posix-regex/leftmost-longest-divergence` | `tests/xsh/stdlib/regex.xsh::test_regex_module_and_methods` | `./zig build test-unit -Dmodule=posix-regex` | `any` | `none` | behavior/required |
| `process/failed-spawn-hygiene` | `tests/xsh/process-failure-ownership.xsh::test_repeated_failed_spawns_leave_no_children_or_descriptors` | `./zig build test-unit -Dmodule=process` | `any` | `none` | behavior/required |
| `process/process-group-leader` | `tests/xsh/stdlib/process_prims.xsh::test_children_lead_their_own_process_group_and_can_be_signaled_as_a_group` | `./zig build test-unit -Dmodule=process` | `any` | `none` | behavior/required |
| `process/stream-break-reaps` | `tests/xsh/process-stream-ownership.xsh::test_break_reaps_process_stream_before_continuing` | `./zig build test-unit -Dmodule=process` | `any` | `none` | behavior/required |
| `process/stream-proof-status` | `tests/xsh/process-stream-proof.xsh::test_default_process_stream_retains_its_initializer_proof` | `./zig build test-unit -Dmodule=process` | `any` | `none` | behavior/required |
| `regex/literals` | `tests/xsh/regex-literals.xsh::test_regex_literals_preserve_raw_patterns_and_existing_operations` | `./zig build test-unit -Dmodule=regex` | `any` | `none` | behavior/required |
| `regex/module-basics` | `tests/xsh/stdlib/regex.xsh::test_regex_module_and_methods` | `./zig build test-unit -Dmodule=regex` | `any` | `none` | behavior/required |
| `regex/utf8-defaults` | `tests/xsh/regex-literals.xsh::test_regex_literal_defaults_and_dynamic_compile_errors` | `./zig build test-unit -Dmodule=regex` | `any` | `none` | behavior/required |
| `rootfs/fs-xattr-follow-symlink` | `tests/xsh/stdlib/fs_xattr.xsh::test_xattrs_follow_control_keeps_symlink_and_target_attributes_separate` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/fs-xattr-invalid-inputs` | `tests/xsh/stdlib/fs_xattr.xsh::test_xattrs_invalid_modes_names_and_missing_paths_fail` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/fs-xattr-round-trip` | `tests/xsh/stdlib/fs_xattr.xsh::test_xattrs_round_trip_binary_and_empty_values_with_strict_modes` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/metadata-preserve-attributes` | `tests/fs_transfer/metadata.rs::metadata_preserves_xattrs_acl_mode_and_timestamps` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/metadata-sparse-copy` | `tests/xsh/stdlib/fs_prims.xsh::test_copy_file_preserves_holes_unless_told_not_to` | `./zig build test-unit -Dmodule=rootfs` | `macos` | `none` | behavior/required |
| `rootfs/metadata-sparse-copy-linux` | `tests/xsh/stdlib/fs_prims.xsh::test_copy_file_preserves_holes_unless_told_not_to` | `./zig build test-unit -Dmodule=rootfs` | `linux-x86_64` (musl) | Large source data gap by native `SEEK_DATA` / `SEEK_HOLE` | behavior/required; native x86-64 musl record and replay passed ([receipt](evidence/bpoz-317/native-linux-sparse-copy.md)) |
| `rootfs/mkdir-parents-and-symlink-escape` | `tests/xsh/stdlib/fs_root_methods.xsh::test_fs_root_mkdir_with_parents_accepts_an_existing_directory_only` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/rename-refuses-clobber` | `tests/xsh/stdlib/fs_root_methods.xsh::test_fs_root_rename_refuses_to_clobber_unless_asked` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/symlink-stays-beneath-root` | `tests/xsh/stdlib/fs_root_methods.xsh::test_fs_root_methods_keep_mutation_defaults_and_symlink_confinement` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-collision-policy` | `tests/fs_transfer/publication.rs::policy_decisions_match_the_collision_matrix_without_mutation` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-copy-file-counters` | `tests/fs_transfer/copy.rs::copy_reports_logical_streamed_and_hole_bytes` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-copy-tree-nested-and-symlinks` | `tests/fs_transfer/tree.rs::tree_preserves_bytes_symlinks_and_hardlink_groups` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-destination-inside-source` | `tests/fs_transfer/tree.rs::transfer_rejects_a_destination_inside_the_source_tree` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-publication-leaves-no-staging` | `tests/fs_transfer/interruption.rs::killing_publication_at_each_journal_step_leaves_a_complete_destination` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-replace-same-size-same-mtime` | `tests/fs_transfer/publication.rs::replace_transfers_same_size_same_mtime_drift_while_no_clobber_skips_it` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/transfer-unsupported-fifo` | `tests/fs_transfer/preservation.rs::unsupported_fifo_fails_without_publishing_a_partial_tree_with_readonly_files` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/write-atomic-regular-or-absent` | `tests/xsh/stdlib/fs_root_write_atomic.xsh::test_write_atomic_regular_or_absent_names_what_it_refuses` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `rootfs/write-atomic-replaces-symlink` | `tests/xsh/stdlib/fs_root_write_atomic.xsh::test_write_atomic_defaults_replace_a_symlink_itself` | `./zig build test-unit -Dmodule=rootfs` | `any` | `none` | behavior/required |
| `ssh/agent-identity-fingerprint` | `src/modules/ssh.rs::config_from_options::agent_identity_requires_a_sha256_fingerprint` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/exec-certainty-accessor` | `tests/xsh/ssh-connect.xsh::ssh_certainty_field_and_accessor_agree` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/exec-certainty-wire` | `tests/xsh/ssh-connect.xsh::ssh_certainty_displays_as_its_wire_string` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/exec-command-string-not-argv` | `tests/xsh/ssh-exec.xsh::ssh_exec_reports_status_and_output` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/explicit-fingerprint-admission` | `docs/ssh.md::Trust` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/identity-options-are-explicit` | `tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/identity-path-admission` | `src/modules/ssh.rs::config_from_options::identity_paths_are_explicit` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/known-hosts-entry-admission` | `docs/ssh.md::Trust` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/known-hosts-trust-required` | `tests/xsh/ssh-connect.xsh::test_ssh_connect_requires_exactly_one_trust_and_identity` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `ssh/session-opaque-handle` | `tests/xsh/ssh-session.xsh::ssh_session_cannot_be_built_from_a_record` | `./zig build test-unit -Dmodule=ssh` | `any` | `none` | behavior/required |
| `sys/capabilities` | `xsh@88c37ad:tests/linux_priv.rs::test_privileges_report_sorted_capability_numbers_and_the_kernel_limit` | — | `any` | `none` | fixture/supplementary |
| `sys/daemon-signals` | `xsh@88c37ad:tests/xsh/stdlib/unix_daemon.xsh::test_signal_capture_rejects_uncatchable_and_hook_conflicts` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/ipc-validation` | `xsh@88c37ad:tests/xsh/stdlib/linux_ipc.xsh::test_linux_ipc_name_bytes_reject_embedded_nul_without_truncation` | — | `any` | `none` | fixture/supplementary |
| `sys/netlink-ack` | `xsh@88c37ad:tests/xsh/stdlib/linux_netlink_route_request.xsh::test_acknowledgement_carries_the_numbers_the_call_assigned` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/netlink-attributes` | `xsh@88c37ad:tests/xsh/stdlib/linux_netlink_fake.xsh::attributes` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/netlink-constants` | `xsh@88c37ad:tests/xsh/stdlib/linux_net.xsh::test_net_constants_name_the_kernel_abi` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/netlink-header` | `xsh@88c37ad:tests/xsh/stdlib/linux_netlink_route_request.xsh::message` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/poll-validation` | `xsh@88c37ad:tests/xsh/stdlib/unix_poll.xsh::test_unix_poll_fds_validates_requests` | `./zig build test-unit -Dmodule=sys` | `any` | `none` | behavior/required |
| `sys/sampling` | `xsh@88c37ad:tests/xsh/stdlib/linux_sampling.xsh::test_linux_sample_decodes_shared_process_cpu_memory_and_disk_counters` | — | `any` | `none` | fixture/supplementary |
| `sys/sampling-malformed` | `xsh@88c37ad:tests/xsh/stdlib/linux_sampling.xsh::test_linux_sample_rejects_missing_and_malformed_required_counters` | — | `any` | `none` | fixture/supplementary |
| `sys/utmp` | `xsh@88c37ad:tests/xsh/stdlib/unix_sessions.xsh::test_read_utmp_decodes_every_field` | — | `any` | `none` | fixture/supplementary |
| `text/case-mapping` | `src/modules/text.rs::lower_text` | `./zig build test-unit -Dmodule=text` | `any` | `none` | behavior/required |
| `text/invalid-utf8-policy` | `tests/xsh/stdlib/bytes.xsh::test_bytes_methods_and_decode_errors` | `./zig build test-unit -Dmodule=text` | `any` | `none` | behavior/required |
| `text/whitespace-trim-fields` | `tests/xsh/stdlib/text.xsh::test_text_fields_selects_runs_or_literal_delimiters` | `./zig build test-unit -Dmodule=text` | `any` | `none` | behavior/required |
| `text/wrap-rejects-nonpositive-width` | `tests/xsh/stdlib/text.xsh::test_text_wrap_rejects_a_non_positive_width` | `./zig build test-unit -Dmodule=text` | `any` | `none` | behavior/required |
| `text/wrap-scalar-width` | `tests/xsh/stdlib/text.xsh::test_text_wrap_fills_lines_and_cuts_overlong_words` | `./zig build test-unit -Dmodule=text` | `any` | `none` | behavior/required |
| `toml/input-forms` | `tests/xsh/stdlib/config-codecs.xsh::test_toml_arrays_of_tables_and_explicit_representation_limits` | `./zig build test-unit -Dmodule=toml` | `any` | `none` | behavior/required |
| `toml/schema-tables` | `tests/xsh/schema-validation-boundaries.xsh::test_decoded_tables_and_objects_require_as_string_keyed_maps` | `./zig build test-unit -Dmodule=toml` | `any` | `none` | behavior/required |
| `toml/write-roundtrip` | `tests/xsh/stdlib/config-codecs.xsh::test_toml_encoding_roundtrips_and_preserves_failed_destinations` | `./zig build test-unit -Dmodule=toml` | `any` | `none` | behavior/required |
| `trust/validate-root-bundle-accepts-valid-pem` | `tests/xsh/stdlib/net_trust.xsh::test_net_validate_root_bundle_accepts_each_valid_pem_certificate` | `./zig build test-unit -Dmodule=trust` | `any` | `none` | behavior/required |
| `trust/validate-root-bundle-rejects-invalid-material` | `tests/xsh/stdlib/net_trust.xsh::test_net_validate_root_bundle_rejects_empty_raw_der_and_mixed_invalid_pem` | `./zig build test-unit -Dmodule=trust` | `any` | `none` | behavior/required |
| `trust/validate-root-bundle-text-and-markers` | `crates/xsh-net/src/trust.rs::root_bundle_validation` | `./zig build test-unit -Dmodule=trust` | `any` | `none` | behavior/required |
| `walk/glob-components` | `tests/xsh/stdlib/path_glob.xsh::test_path_glob_matches_below_the_receiver++test_path_rglob_matches_at_any_depth_in_byte_order++test_path_glob_rejects_patterns_that_are_not_relative` | `./zig build test-unit -Dmodule=walk` | `any` | `none` | behavior/required |
| `walk/hidden-and-order` | `tests/xsh/stdlib/fs.xsh::test_fs_files_dynamic_walk_flags_are_evaluated+xsh@88c37ad+src/modules/fs.rs::walk_filesystem` | `./zig build test-unit -Dmodule=walk` | `any` | `none` | behavior/required |
| `walk/ignore-precedence` | `tests/xsh/stdlib/fs.xsh::test_fs_walk_honors_gitignore_by_default_and_can_disable_it+xsh@88c37ad+src/modules/fs.rs::walk_filesystem` | `./zig build test-unit -Dmodule=walk` | `any` | `none` | behavior/required |
| `walk/linux-fixture` | `tests/xsh/stdlib/path_glob.xsh::test_path_rglob_matches_at_any_depth_in_byte_order+xsh@88c37ad+src/runtime/eval.rs::glob_pattern_components` | `./zig build test-unit -Dmodule=walk` | `any` | `none` | behavior/required |
| `walk/linux-fixture/non-utf8-byte-name` | `tests/xsh/stdlib/path_glob.xsh::test_path_rglob_matches_at_any_depth_in_byte_order+xsh@88c37ad+src/modules/fs.rs::walk_filesystem` | `./zig build test-unit -Dmodule=walk` | `linux` | `none` | behavior/required |
| `walk/non-utf8-name` | `tests/xsh/stdlib/path_glob.xsh::test_path_rglob_matches_at_any_depth_in_byte_order++dmtrKovalenko/zlob@50335fe+rust/tests/walk_unicode_paths.rs` | `./zig build test-unit -Dmodule=walk` | `linux` | `none` | behavior/required |
| `yaml/aliases-merges` | `tests/xsh/stdlib/config-codecs.xsh::test_yaml_aliases_merges_and_duplicate_keys` | `./zig build test-unit -Dmodule=yaml` | `any` | `none` | behavior/required |
| `yaml/encode-roundtrip` | `tests/xsh/stdlib/config-codecs.xsh::test_yaml_encoding_roundtrips_nested_values_and_files` | `./zig build test-unit -Dmodule=yaml` | `any` | `none` | behavior/required |
| `yaml/scalars-tags` | `tests/xsh/stdlib/config-codecs.xsh::test_yaml_12_scalars_preserve_quoted_types_and_bytes` | `./zig build test-unit -Dmodule=yaml` | `any` | `none` | behavior/required |
| `yaml/sequence-framing` | `tests/xsh/stdlib/codec-sequences.xsh::test_codec_sequences_stop_yaml_and_header_failures` | `./zig build test-unit -Dmodule=yaml` | `any` | `none` | behavior/required |
| `yaml/sequence-recovery` | `tests/xsh/stdlib/codec-sequences.xsh::test_codec_sequences_stop_yaml_and_header_failures` | `./zig build test-unit -Dmodule=yaml` | `any` | `none` | behavior/required |

## Final foundation-repair verdict

The review of `4626b36e` found material defects behind the M0–M4 `done`
statuses. The focused repair campaign (BPOZ-73…BPOZ-87, plus BPOZ-11's
technical qualification and BPOZ-14's root CI) closes every independently
actionable finding. This tree qualifies a **noninteractive foundation** only;
the `zxsh` campaign in `docs/roadmap.md` builds on it without changing that
verdict.

| Review finding | Fix | Regression / evidence |
| --- | --- | --- |
| `RESOLVE_BENEATH` encoded as `0x01` (`RESOLVE_NO_XDEV`) | BPOZ-74 pins all six UAPI resolve bits and uses `0x08` | Same-mount `../outside` symlink refused for read/write/create/stat on native linux/arm64; zero executed when not Linux |
| Process deadline joined a blocked stdin writer unconditionally | BPOZ-75 gives the writer a stop flag, non-blocking fd and absolute deadline shared with status wait | 100 ms exchange returns ~101–105 ms (base ~3059 ms); non-reading child, early close, concurrent streams, cancellation and post-spawn allocation failure covered |
| Public Linux netlink entrypoints uncompilable and unsafe | BPOZ-76 fixes errno/error sets, payload ownership, aligned multipart decoding, deadlines, truncation and generic headers | External consumer compiled for native, `x86_64-linux` and `aarch64-linux`; aligned two-message repro fails at `4626b36e`; live `nlctrl`/`RTM_GETLINK` on linux/arm64 |
| Completed net operations retained forever; `quiesce` silent | BPOZ-77 adds handle retirement and drain-gated reclamation plus `quiesceResult` | 1000 sequential jobs retain 0 operations (peak 3, 1000 reclaimed); `.drained`, `.incomplete`, `.timed_out` asserted; M3 asserts `.drained` |
| JSON source limit returned a valid prefix; regex diverged from regex-lite | BPOZ-78 rejects oversized input and compiles regex-lite ASCII classes/boundaries in the adapter | `nullfalse`/4 regression plus boundary limits; two pinned-XSH regex cases; 156-case oracle check |
| TLS 1.2 ChaCha used an AES-GCM nonce layout; protected records dispatched before authentication | BPOZ-79 implements RFC 7905 §2, authenticates every protected record before dispatch, wipes key schedules and requires two-way authenticated closure | tlslite-ng/tlsfuzzer 6 passed / 0 skipped including ChaCha; deterministic record-layout regression fails at `4626b36e` |
| Strict-KEX markers required on rekey | BPOZ-80 retains connection-wide strict-KEX state and ignores later markers | Client- and peer-initiated rekeys against pinned OpenSSH/Dropbear with busy channels; M4 rekey no longer uses the same implementation |
| Exported packages repaired by gates; dev dependency leak | BPOZ-81 ships complete production inputs and notices, removes gate repairs and process's unconditional `testingx` resolution | Unmodified exports with original checkout and snapshot denied, fresh caches, relocation; 561 files / 12052 KiB acquired |
| Milestone scenarios measured less than their labels | BPOZ-82 makes M1 reader-backed and M3 a composed transfer | M1 6 pass / 0 fail / 0 skip; M3 2 pass / 0 fail / 0 skip; mid-body cancellation with surviving sibling and `.drained` assertion |
| Gate claims conflated implementation, behavior, interoperability, platform and approval | BPOZ-73 adds the authoritative case→runner→target→capability registry, real runners in `verify`, executed-work accounting and negative controls | 7/7 negative controls behave as intended; missing runner, fake not-run success and absent capability all fail a required profile |
| Linux gate required macOS `sandbox-exec`; no native evidence or CI | BPOZ-83 adds Linux isolation and `qualify` mode; BPOZ-14 installs the root workflow | Native linux/arm64 evidence retained with revision, compiler, target and libc; emulated amd64 recorded unavailable with zero compiler invocations |
| `offline-check` masked setuid bits in the macOS sandbox | BPOZ-86 grants only `file-write-setugid` and probes the capability explicitly | Two consecutive `offline-check` passes in checkout and relocated phases; `UNAVAILABLE` with the observed mode when a host cannot preserve it |
| M1 supervisor deadlocked on native Linux | BPOZ-87; the landed fix replaces a per-waiter barrier with a timestamp overlap proof | Pre-fix `timeout 300 ./scripts/gate.sh M1` → 124; after fix macOS 154 s and native linux/arm64 184 s, 7 pass / 0 fail / 0 skip each |
| Native crypto qualification and root default | BPOZ-11 records measurements; root defaults to `native` and refuses libcrypto in release profiles | 4742 pass / 0 fail / 294 skip vectors, 3611 graviola agreements, Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks |
| Cancelling the task that owns an exchange could not release a blocked stdin writer | The final writer wait is a cancellable `Io.sleep`; deferred settlement still joins the writer on every exit | No-deadline blocked-stdin regressions after output EOF and with uncaptured outputs, both bounded and settled |
| Netlink could report an ACK it never received | `collect` takes an explicit single/ACK/multipart completion policy and returns `error.Incomplete` before the required terminal | Later-ACK, split-dump and budget-exhaustion regressions; `routeRequest` now requires a successful terminal |
| A required case could be skipped while its module looked green | Every replay emits `xsh-contract: case <case> pass` after its assertions, and the report requires that line; the results validator checks exits, lanes and complete case/lane sets | Missing-case, missing-lane, failed-exit, unsatisfied-case and zero-work controls all fail as intended |
| The M3 gate's accept loop could not be woken before its server thread joined | The server is marked stopping and a loopback probe wakes accept; the listener closes only after the thread joins | `gate-m3` passes fresh and relocated on macOS arm64 |
| The Linux `all` profile omitted most contract runners | The `tests` profile derives its module lanes from the registry and requires the live netlink cases to execute | Native linux/arm64 logs show all required cases marked with their per-case execution lines |
| The net admission-bounds case let either operation take the single active permit, deadlocking `wait` when the second won | The replay waits for the first operation's DNS phase before admitting the second | 50 filtered runs of the admission case finish with zero hangs; the case stays in the required suite |
| A sparse-copy observation recorded where the filesystem did not report holes was replayed on filesystems that do | The replay reports `skipped-target` off the recording host instead of rewriting the recorded bytes | Linux logs carry `xsh-contract: case rootfs/metadata-sparse-copy skipped-target`; no silent expectation change |

**Blockers.** Production approval of the native crypto backend (BPOZ-11) is
the owner's explicit final step and is deliberately not closed by any gate.
Native linux/x86_64 runs in CI; no emulated run is claimed as a pass. Third-party audit and formal
`dudect` are not available on this host; the in-tree Welch screen is the
recorded timing evidence.

**Native evidence status.** A full native macOS arm64 `verify` runs all 42
lanes and validates all 156 registry cases at one frozen revision. A native
linux/arm64 `qualify` runs eight profiles in the digest-pinned container at
that same revision. Both records carry the exact revision, compiler and
execution class. The `tests` profile keeps every required contract case in coverage:
host-specific observations are reported as `skipped-target`, not rewritten, and
a runner that prints no execution marker fails its case.

**Latest native receipt.** `VERIFY_EXECUTION=native ./zig build verify` at
`22753f6962d6511b251ffe14d4d51e559539efe1` on macOS 27.2 arm64 with Zig
0.17.1 and the native crypto backend exited 0: 42 of 42 lanes passed; of the
156 registry cases, 142 required cases passed, 3 required cases were
`skipped-target` (Linux-only), and 11 supplementary fixtures passed. The SSH
peer lane passed 8 scenarios and skipped Dropbear's cancellation scenario,
whose peer ignored one TERM. Receipts are local native runs; reproduce one
with the command above, which writes `zig-out/verify/run.*/results.json`.

**Verdict.** The advertised noninteractive foundation contracts are true in
the committed tree, unmodified exported consumers build and run with the
original checkout and development packages unavailable, and independent TLS
and SSH peers are exercised. This is a credible foundation for a later XSH
port; it is not production approval and does not qualify parsing, evaluation,
XSH values or effect semantics, which stay in the interpreter repository.
