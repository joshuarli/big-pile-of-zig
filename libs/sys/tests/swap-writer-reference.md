# BPOZ-106 owned image writer qualification

This source is independent of #226. Both main `23bee85a` and the semantic
stage `be772d5b` have the old swap-layout blob `ab6f490d16eb2b44028f181d100374089b3ec632`.
The new file has SHA-256 `5ae1798355466f8257fd27ec31e55a2081d7367dd57446bf020eb8bfb039f87b`
and Git blob `f78be8763030e6af5a4201f10c9bbc31a647ae28`.

The pinned XSH reference `b29303014`, file
`src/modules/linux/real/device.rs` blob `cd1a180735c6e1ade0ce81bf31ca13dac7f90e24`,
opens the image, gets geometry, rejects too-small areas, acquires entropy,
then seeks and writes prefix, header and magic in order, flushes and syncs.
The caller-owned adapter matches that ordering once size and page geometry
are supplied, preserves first errors and does not claim rollback. Existing
checked geometry bounds remain intact, including the intentional refusal
rather than truncation above the on-wire final-page limit.

## Qualification

- Actual project-launcher Zig 0.17.1 payload
  `aa10ce205950818f20af75b6a34c9b1adeca1e0badb976377a2e37fe0bdde051`;
  standalone `zig test libs/sys/src/linux/swap_layout.zig -target x86_64-linux-musl -O Debug`
  (isolated identical source and adjacent scanner fixtures).
- 11/11 tests passed, no skips: original four swap and five scanner tests,
  and two new writer tests. Nine first-fault positions are individually
  injected; all completed writes and untouched bytes are checked, invalid
  geometry calls no driver methods. The second new test writes, flushes,
  syncs and reads a private ordinary file, comparing every byte and exact
  length, not merely the magic.
- Test executable SHA-256
  `57e26ea6fa448e56337c08b12057d6d76580f1e3e80046e7a066139c41e54da9`;
  ELF x86-64 static, no interpreter and no dynamic section. Full-rule
  Ziglint and pinned format check both passed (baseline and candidate lint 0).
- Independent real Rust reference executable SHA-256
  `f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc` ran on Linux AMD64 UID 1000, effective capabilities 0.
  Construct ordinary private files with byte `(i * 31 + 17) % 251`, and run
  `use linux` then `linux.mkswap(p"<owned-image>")?`. On success normalize
  only the 16 UUID bytes at 1036 to `00 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e ff`.
  Compare every byte to the independently specified layout; on failure
  verify unchanged original bytes. Page size 4096.

| Input bytes | Rust exit | Normalized image SHA-256 |
| --- | --- | --- |
| 0 | 3 | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| 4096 | 3 | `bb50289f8b754449c732d87f74370bea84c1a4e496f39389f428065b20057c9d` |
| 40959 | 3 | `37609e4eb796df2eefb40de83be28a23aa047172e445736462fb58f46a9a63ab` |
| 40960 | 0 | `fd2000cef3bbae1c63ea3a0870dcc36c76052606502da07fa088102c6e1ff282` |
| 40961 | 0 | `93e24aae5869020e1d69588154ca166ef681356c8e94f357186bcf57263aa197` |
| 45055 | 0 | `7e829be12f11e8ea5031f8273d45c627d856a78bc1c648e83c2146d4322137dd` |
| 45056 | 0 | `49ac4d6174d65a5ed2b190d477a55856bfd0a19edd3951117e9bfcf79ce548fd` |
| 45075 | 0 | `9ee88af4daaa296f02f53ac027357cb0fa01e7f38b747ff4eadebd694d377977` |
| 1048576 | 0 | `7488c02ded64a719b80467bcab282042cd4378a1b0c7f647b8f0abf1a592d3bf` |

All nine outcomes matched the independent byte oracle. The three rejected
inputs reported `linux-mkswap: swap area needs to be at least 10 pages`.
The candidate's fixture oracle uses the same input/UUID pattern, and its
existing pure tests cover additional page sizes. The new real-file replay
covers the 45075-byte success; the other lengths are pure-fixture controls.

## Remaining integration boundaries

No existing runtime call was changed. #226 stages ordinary-file partition
adapter and read-only block observations, lazy discovery and pure PID1 wait
arbitration; these are separate from swap writes. The future ZXSH adapter
must acquire the actual image, perform the reference geometry query/fallback,
supply entropy, own descriptors, translate first errors, and qualify the
script-visible `linux.mkswap` call in the pinned full product. The real
block-device/loop/mount/supervisor capability gates remain. No live swap
activation, block-device writes, namespace changes, mounts or PID1 mutations
were executed. This evidence does not close BPOZ-106.
